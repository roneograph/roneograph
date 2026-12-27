import Foundation
import Observation
import ScannerKit

/// One scan while it is captured, reviewed and sent; every change is saved right away.
@MainActor @Observable
public final class ScanModel: Identifiable {
    public enum PDFState: Equatable {
        case idle, building, failed, storageFull
        case ready(url: URL, size: Int)
    }

    /// What the PDF depends on; a change triggers a new PDF.
    public struct PDFInputs: Equatable {
        var name: String
        var title: String
        var comment: String?
        var details: DocumentDetails
        var pages: [ScanPage]
    }

    /// What Review makes the PDF for: its inputs, and another try once a build failed.
    public struct PDFRequest: Equatable {
        var inputs: PDFInputs
        var attempt: Int
    }

    public let id: UUID
    public private(set) var scan: Scan
    /// Page edits not applied yet.
    public private(set) var updating = 0
    public private(set) var pdf = PDFState.idle
    /// What the ready PDF was made from, to tell whether it is still current.
    private var pdfMadeFrom: PDFInputs?
    private var pdfAttempt = 0
    /// The PDF being made; another build waits for it, so two never run at once.
    @ObservationIgnored private var pdfBuild: Task<Void, Never>?
    /// Replaced in tests, to hold or count builds.
    @ObservationIgnored var makePDFData: @concurrent @Sendable (Scan) async throws -> Data
    /// Replaced in tests, to fail reading the page.
    @ObservationIgnored var readDocument: @concurrent @Sendable (ScanPage, UUID, OwnerMatcher, KnownIssuers) async throws -> DetectedDocument?
    /// Replaced in tests, to fail saving.
    @ObservationIgnored var saveScan: (Scan) throws -> Void
    public private(set) var failure: String?
    private let processor: ScanProcessor
    private let settings: SettingsStore
    /// Called with the scan after every save, so the list of scans stays current without reading the store again.
    @ObservationIgnored var didSave: ((Scan) -> Void)?
    /// Called when the stored scan is deleted because no page is left.
    @ObservationIgnored var didDeleteStoredScan: ((UUID) -> Void)?
    /// Called when pages are added to a scan on its way to Paperless, whose upload must stop as it lacks them.
    @ObservationIgnored var didStopArchiving: ((UUID) -> Void)?
    /// The other scans, whose names this one cannot take.
    @ObservationIgnored var otherScans: () -> [Scan] = { [] }
    /// The correspondents or document types of the Paperless server of an owner once read, set by the app model; nil for an owner not connected.
    @ObservationIgnored var paperless: (Owner, PaperlessObjectKind) -> PaperlessMatcher? = { _, _ in nil }
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var isDeleted = false
    /// True from the camera starting the scan until its capture is done: until then, the camera can take its last page, leaving no scan.
    public private(set) var isNew: Bool
    private let now: @Sendable () -> Date

    public init(scan: Scan, processor: ScanProcessor, settings: SettingsStore, now: @escaping @Sendable () -> Date = Date.init) {
        self.id = scan.id
        var scan = scan
        if scan.owner == nil { scan.owner = ScanOwner(id: settings.value.defaultOwnerID, isDefault: true) }
        self.scan = scan
        isNew = scan.pages.isEmpty && scan.pending.isEmpty
        self.processor = processor
        self.settings = settings
        self.now = now
        makePDFData = { scan in try await processor.pdfData(of: scan) }
        readDocument = { [created = scan.created] page, scanID, owners, knownIssuers in try await processor.detectDocument(on: page, scanID: scanID, scanned: created, owners: owners, knownIssuers: knownIssuers) }
        saveScan = { [store = processor.store] in try store.save($0) }
        for page in scan.pending { process(page) }
    }

    private var store: ScanStore { processor.store }
    public var pdfInputs: PDFInputs { PDFInputs(name: scan.name, title: scan.title, comment: scan.comment, details: scan.details, pages: scan.pages.map(\.unread)) }
    public var pdfRequest: PDFRequest { PDFRequest(inputs: pdfInputs, attempt: pdfAttempt) }
    public var fallbackTitle: String { FileNamer.fallback(for: scan.created) }
    /// The name a typed name becomes: trimmed, with single spaces, the first suggestion or the date when empty.
    public func finalName(_ name: String) -> String { FileNamer.finalName(name, fallback: scan.suggestions.first ?? fallbackTitle) }
    /// Pages captured but not processed yet.
    public var processing: Int { scan.pending.count }
    /// The pages, counting the ones still processed.
    var pageCount: Int { scan.pageCount }
    /// Pages captured but not processed yet that come after the others, not in the place of one taken again.
    public var addedPagesProcessing: Int { pageCount - scan.pages.count }
    public var isEmpty: Bool { scan.pages.isEmpty && scan.pending.isEmpty }
    public var isBusy: Bool { processing > 0 || updating > 0 }
    /// Whether the first page is to be read, after the text of the page just made, or is being read.
    private var readsPage = false
    /// True until the first page is read, while a page is still being processed or read; false once reading failed with nothing left in flight.
    public var isReading: Bool { scan.read == nil && (processing > 0 || readsPage) }
    /// The name remembered for the issuer, while it is the name of the scan.
    public var rememberedName: String? { scan.remembered.contains(.name) ? scan.title : nil }
    /// Where the PDF goes and how it is named.
    public var owner: Owner { settings.value.owner(scan.owner?.id) }
    /// True when nothing on the page told the owner and none was chosen: the scan got the default owner.
    public var hasDefaultOwner: Bool { scan.owner?.isDefault ?? true }
    /// Under Owner in Review: "Default" while the scan has the default owner because nothing told another one, or what on the page told it.
    public var ownerCaption: String? {
        if hasDefaultOwner { return owner.id == settings.value.defaultOwnerID ? "Default" : nil }
        switch scan.owner?.clue {
        case .name: return "Its name is on the page"
        case .address: return "Its address is on the page"
        case nil: return nil
        }
    }
    public var fileNameFormat: FileNameFormat { owner.fileNameFormat }

    /// The file name a name and details get with the format of the owner, before avoiding collisions.
    /// A name the user typed is kept as typed; a suggested one leaves out what a custom format already shows.
    func fileName(for title: String) -> String {
        fileNameSegments(for: title).map(\.text).joined()
    }

    public func previewURL(of page: ScanPage) -> URL { store.previewURL(scanID: scan.id, pageID: page.id) }
    public func photoURL(of page: ScanPage) -> URL { store.photoURL(scanID: scan.id, pageID: page.id) }

    /// Waits until every captured page and every edit is done.
    public func waitUntilIdle() async {
        while let current = queue {
            await current.value
            if queue == current { return }
        }
    }

    /// Captures and edits run one at a time, in order, each starting from the result of the previous one.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            guard !isDeleted else { return }
            await work()
        }
    }

    /// Like `enqueue`, for work on page images, which also waits for the page work of other scans.
    private func enqueuePageWork(_ work: @escaping @MainActor () async -> Void) {
        let gate = processor.gate
        enqueue { [self] in
            await gate.run {
                guard !isDeleted else { return }
                await work()
            }
        }
    }

    // MARK: Capture

    /// Saves the photo and the scan right away, then makes the page; false when the photo could not be saved, and the page is lost.
    /// A scan sent or on its way to Paperless is not sent anymore, as its new pages were not.
    /// The page takes the place of the one it `replaces`, which stays until then.
    @discardableResult
    public func addPhoto(_ data: Data, liveQuad: Quad?, replacing replaces: UUID? = nil) -> Bool {
        let pending = PendingPage(liveQuad: liveQuad, replaces: replaces)
        do {
            try store.savePhoto(data, scanID: scan.id, pageID: pending.id)
        } catch {
            fail("A page could not be processed", because: error)
            return false
        }
        scan.pending.append(pending)
        scan.sent = nil
        if scan.archiving?.isInProgress == true {
            scan.archiving = nil
            didStopArchiving?(id)
        }
        save()
        process(pending)
        return true
    }

    /// A page that fails while the app is not active, where the GPU cannot be used, is made again once the app is active, before the pages captured after it.
    private func process(_ pending: PendingPage) {
        let gate = processor.gate
        enqueue { [self] in
            while await gate.run({ await make(pending) }) {}
            while await gate.run({ await read(pending.id) }) {}
        }
    }

    /// Returns true when the page failed while the app was not active, to be made again.
    private func make(_ pending: PendingPage) async -> Bool {
        guard !isDeleted else { return false }
        let processor = processor, scanID = scan.id
        do {
            let page = try await Task.detached(priority: .userInitiated) {
                try await processor.addPage(pending, scanID: scanID)
            }.value
            guard !isDeleted else { return false }
            scan.pending.removeAll { $0.id == pending.id }
            let replaced = scan.pages.firstIndex { $0.id == pending.replaces }
            if let replaced {
                scan.pages[replaced] = page
            } else {
                scan.pages.append(page)
            }
            if save(), replaced != nil, let old = pending.replaces { store.deletePageFiles(scanID: scanID, pageID: old) }
            if scan.pages.first?.id == page.id || scan.read == nil { readsPage = true }
        } catch {
            guard !isDeleted else { return false }
            if processor.gate.isPaused { return true }
            scan.pending.removeAll { $0.id == pending.id }
            store.deletePageFiles(scanID: scanID, pageID: pending.id)
            if isEmpty {
                deleteStoredScan()
            } else {
                save()
            }
            fail("A page could not be processed", because: error)
        }
        return false
    }

    public func finishCapture() {
        isNew = false
    }

    /// Reads the text of the page, then the first page while it is to be read; returns true when either failed while the app was not active, to be read again once it is.
    private func read(_ id: UUID) async -> Bool {
        if await readText(of: id) { return true }
        if readsPage { await readFirstPage() }
        return readsPage
    }

    /// Reads the text of the page unless it is read already, which the PDF then reuses; returns true when it failed while the app was not active, to be read again once it is.
    private func readText(of id: UUID) async -> Bool {
        guard !isDeleted, let page = scan.pages.first(where: { $0.id == id }), page.reading == nil else { return false }
        let processor = processor, scanID = scan.id
        do {
            let lines = try await Task.detached(priority: .userInitiated) {
                try await processor.text(of: page, scanID: scanID)
            }.value
            guard !isDeleted, let index = scan.pages.firstIndex(where: { $0.id == id }) else { return false }
            scan.pages[index].reading = PageReading(lines: lines, analysis: scan.pages[index].analysis)
            save()
            return false
        } catch {
            return !isDeleted && processor.gate.isPaused
        }
    }

    /// Where a page is in the scan, from 1.
    public func number(of page: UUID) -> Int? {
        scan.pages.firstIndex { $0.id == page }.map { $0 + 1 }
    }

    /// Keeps a page that needs a look as it is: nothing warns of it anymore.
    public func keepPage(_ id: UUID) {
        guard let index = scan.pages.firstIndex(where: { $0.id == id }), scan.pages[index].problem != nil else { return }
        scan.pages[index].reading = .kept
        save()
    }

    /// Keeps `readsPage` set while the page is to be read again, as reading it failed while the app was not active.
    private func readFirstPage() async {
        readsPage = true
        if !isDeleted, let first = scan.pages.first {
            readsPage = await suggestNames(from: first)
        } else {
            readsPage = false
        }
    }

    /// Reads the details and names on the first page; what the user corrected for the same issuer before wins over what was read.
    /// A scan with the default owner gets the owner whose name or address is on the page, or else the one remembered for the issuer.
    /// When the page cannot be read, it is read again after the next page; returns true when it failed while the app was not active, to be read again once it is.
    private func suggestNames(from page: ScanPage) async -> Bool {
        let readDocument = readDocument, scanID = scan.id, date = scan.created, owners = settings.value.ownerMatcher, knownIssuers = knownIssuers
        let read: DetectedDocument?
        do {
            read = try await readDocument(page, scanID, owners, knownIssuers)
        } catch {
            return !isDeleted && processor.gate.isPaused
        }
        guard var document = read, !isDeleted else { return false }
        scan.read = ReadDocument(details: document.details, parts: document.parts)
        let learned = settings.learnedIssuer(for: document.keys)
        var remembered = Set<RememberedValue>()
        if let issuer = learned?.issuer {
            if issuer != document.details.issuer { remembered.insert(.issuer) }
            document.details.issuer = issuer
            document.parts.issuer = issuer
        }
        if let documentType = learned?.documentType {
            if documentType != document.details.documentType { remembered.insert(.documentType) }
            document.details.documentType = documentType
        }
        let names = FileNamer.names(for: document.parts, date: date)
        scan.suggestions = names
        scan.suggestedParts = document.parts
        scan.issuerKeys = document.keys
        if scan.areDetailsEditedByUser {
            remembered = []
        } else {
            scan.details = document.details
            scan.isIssuerTyped = learned?.issuer != nil
        }
        if !scan.isNamedByUser, let first = names.first {
            let learnedName = learned?.name.map { FileNamer.finalName($0.name(details: document.details, date: document.details.date ?? date), fallback: first) }
            scan.title = learnedName ?? first
            if let learnedName, learnedName != first { remembered.insert(.name) }
        }
        if hasDefaultOwner {
            if let owner = document.owner, settings.value.hasOwner(owner.id) {
                scan.owner = ScanOwner(id: owner.id, clue: owner.clue)
            } else if let owner = learned?.owner, settings.value.hasSeveralOwners, settings.value.hasOwner(owner) {
                scan.owner = ScanOwner(id: owner)
                remembered.insert(.owner)
            }
        } else if scan.remembered.contains(.owner) {
            remembered.insert(.owner)
        }
        scan.remembered = remembered
        scan.rememberedKeys = learned?.keys ?? []
        nameLikePaperless()
        applyFileName()
        return false
    }

    /// The correspondents of the Paperless server of the scan's owner, or of every owner while the page may still tell the owner, and the issuers the user typed or corrected.
    private var knownIssuers: KnownIssuers {
        let owners = hasDefaultOwner ? settings.value.owners : [owner]
        let correspondents = owners.compactMap { paperless($0, .correspondent) }.flatMap(\.objects).map(\.name)
        let learned = settings.value.learnedIssuers.filter { !$0.keys.contains(where: IssuerKeys.isContextKey) }.compactMap(\.issuer)
        return KnownIssuers(correspondents + learned)
    }

    // MARK: Pages

    /// A scan always keeps a page: only the camera can take the last one, from the new scan it is capturing.
    public var canDeletePage: Bool { scan.pages.count > 1 }
    public var canDeleteCapturedPage: Bool { canDeletePage || isNew }

    public func deletePage(_ id: UUID) {
        guard canDeletePage else { return }
        removePage(id)
    }

    /// Deleting the last page of a new scan deletes the stored scan.
    public func deleteCapturedPage(_ id: UUID) {
        guard canDeleteCapturedPage else { return }
        removePage(id)
    }

    /// The files of the page go once the work queued before is done, so an edit in progress does not write them again.
    /// Without pages left, the stored scan goes too, unless a page still being processed comes in.
    private func removePage(_ id: UUID) {
        scan.pages.removeAll { $0.id == id }
        guard isEmpty || save() else { return }
        enqueue { [self] in
            if isEmpty {
                deleteStoredScan()
            } else {
                store.deletePageFiles(scanID: scan.id, pageID: id)
            }
        }
    }

    /// Moves a page to the place of another one, as when dropping it there.
    public func movePage(_ id: UUID, to target: UUID) {
        guard let from = scan.pages.firstIndex(where: { $0.id == id }), let to = scan.pages.firstIndex(where: { $0.id == target }), from != to else { return }
        scan.pages.insert(scan.pages.remove(at: from), at: to)
        save()
    }

    public func rotatePage(_ id: UUID) {
        editPage(id) { $0.rotate() }
    }

    public func setLook(_ look: PageLook?, of ids: [UUID]) {
        for id in ids {
            editPage(id) { $0.cleanup.look = look }
        }
    }

    /// Flattens the page again from its original photo, with a new outline or the whole photo.
    public func recrop(_ id: UUID, quad: Quad?) {
        update(id) { page, processor, scanID in
            try await processor.recrop(page, scanID: scanID, quad: quad)
        }
    }

    /// Changes how the page is rendered, then redraws its preview.
    private func editPage(_ id: UUID, _ edit: @escaping @Sendable (inout ScanPage) -> Void) {
        update(id) { page, processor, scanID in
            var page = page
            edit(&page)
            try processor.writePreview(of: page, scanID: scanID)
            return page
        }
    }

    /// Applies the change, off the main thread, to the page as it is when its turn comes, then publishes it with a new revision so its image reloads;
    /// a page cut or turned anew has its text read again.
    private func update(_ id: UUID, _ change: @escaping @Sendable (ScanPage, ScanProcessor, UUID) async throws -> ScanPage) {
        updating += 1
        let processor = processor, scanID = scan.id
        enqueuePageWork { [self] in
            defer { updating -= 1 }
            guard let page = scan.pages.first(where: { $0.id == id }) else { return }
            do {
                var changed = try await Task.detached(priority: .userInitiated) { try await change(page, processor, scanID) }.value
                guard let index = scan.pages.firstIndex(where: { $0.id == id }) else { return }
                let replaced = scan.pages[index]
                changed.revision = replaced.revision + 1
                scan.pages[index] = changed
                if save(), changed.crop != replaced.crop { try? FileManager.default.removeItem(at: store.flatURL(scanID: scanID, page: replaced)) }
                _ = await readText(of: id)
            } catch {
                fail("The page could not be changed", because: error)
            }
        }
    }

    // MARK: Name, PDF, sending

    public func rename(_ title: String) {
        scan.title = finalName(title)
        scan.isNamedByUser = true
        scan.remembered.remove(.name)
        let pattern = learnedPattern(for: scan.title)
        learn(scan.details) { $0.name = pattern }
        applyFileName()
    }

    /// Forgets what was remembered for the issuer, and puts back what was read on the page for this scan; the name follows when it was the remembered one or a suggestion.
    public func forget(_ values: Set<RememberedValue>) {
        let restored = values.intersection(scan.remembered)
        guard !restored.isEmpty else { return }
        settings.forget(restored, keys: scan.rememberedKeys)
        if restored.contains(.owner) { scan.owner = ScanOwner(id: settings.value.defaultOwnerID, isDefault: true) }
        var details = scan.details
        var parts = scan.suggestedParts
        if let read = scan.read {
            if restored.contains(.issuer) {
                details.issuer = read.details.issuer
                parts.issuer = read.parts.issuer
                scan.isIssuerTyped = false
            }
            if restored.contains(.documentType) { details.documentType = read.details.documentType }
        }
        let followsSuggestion = restored.contains(.name) || (!scan.isNamedByUser && scan.title == scan.suggestions.first)
        let names = FileNamer.names(for: parts, date: scan.created)
        scan.details = details
        scan.suggestedParts = parts
        scan.suggestions = names
        if followsSuggestion, let first = names.first { scan.title = first }
        scan.remembered.subtract(restored)
        nameLikePaperless()
        applyFileName()
    }

    /// Renames the scan only when the user changed the name they were shown, so a name read meanwhile stays.
    public func applyName(_ name: String, shownName: String) {
        if name != shownName || scan.isNamedByUser { rename(name) }
    }

    /// Sets the issuer or the number only when the user changed the text they were shown, so a value read meanwhile stays.
    public func applyDetail(_ detail: WritableKeyPath<DocumentDetails, String?>, to text: String, shownText: String) {
        if text != shownText { setDetail(detail, to: text) }
    }

    /// The parts of the file name a name gives, and where each comes from.
    public func fileNameSegments(for title: String) -> [FileNameSegment] {
        let isSuggested = (!scan.isNamedByUser && title == scan.title) || scan.suggestions.contains(title)
        return fileNameFormat.segments(name: title, details: scan.details, scanDate: scan.created, suggestedParts: isSuggested ? scan.suggestedParts : nil)
    }

    /// What the next documents from the same issuer will be named after this name; nil when the name is the suggestion or the issuer cannot be recognized again.
    public func learnedPattern(for title: String) -> NamePattern? {
        guard learnsIssuer, !title.isEmpty, title != scan.suggestions.first else { return nil }
        return NamePattern(name: title, details: scan.details, date: scan.details.date ?? scan.created)
    }

    /// Whether corrections can be reused for the next documents from the same issuer.
    public var learnsIssuer: Bool { learnsCorrections(withIssuer: scan.details.issuer) }

    public func learnsCorrections(withIssuer issuer: String?) -> Bool {
        !scan.issuerKeys.learned(for: issuer).isEmpty
    }

    /// Changes the details, the issuer and document type named like the ones of the Paperless server they stand for, a changed issuer being typed;
    /// a typed issuer or a new document type is learned for the next document from the same issuer.
    public func setDetails(_ details: DocumentDetails) {
        let old = scan.details
        let typesIssuer = details.issuer != old.issuer
        let isIssuerTyped = typesIssuer ? details.issuer != nil : scan.isIssuerTyped
        let details = namedLikePaperless(details, issuerTolerance: isIssuerTyped ? .cosmetic : .related)
        guard details != old || isIssuerTyped != scan.isIssuerTyped else { return }
        let learnsIssuer = typesIssuer && details.issuer != old.issuer
        if learnsIssuer || details.documentType != old.documentType {
            learn(details, correctingIssuer: learnsIssuer) { learned in
                if learnsIssuer { learned.issuer = details.issuer }
                if details.documentType != old.documentType { learned.documentType = details.documentType }
            }
        }
        if learnsIssuer { scan.remembered.remove(.issuer) }
        if details.documentType != old.documentType { scan.remembered.remove(.documentType) }
        resuggestNames(from: old, to: details)
        scan.details = details
        scan.isIssuerTyped = isIssuerTyped
        scan.areDetailsEditedByUser = true
        applyFileName()
    }

    private func learn(_ details: DocumentDetails, correctingIssuer: Bool = false, _ change: (inout LearnedIssuer) -> Void) {
        let keys = scan.issuerKeys.learned(for: details.issuer, correctingIssuer: correctingIssuer)
        let contextual = keys.contains(where: IssuerKeys.isContextKey)
        let inherited = contextual && !correctingIssuer ? settings.learnedIssuer(for: scan.issuerKeys) : nil
        var copiedPreferences = false
        settings.learn(keys: keys, label: details.issuer ?? scan.issuerKeys.layoutIssuer ?? scan.issuerKeys.issuer) { learned in
            if contextual {
                if learned.isEmpty, let inherited, inherited.issuer == details.issuer {
                    learned.name = inherited.name
                    learned.documentType = inherited.documentType
                    learned.owner = inherited.owner
                    copiedPreferences = true
                }
                learned.issuer = details.issuer
            }
            change(&learned)
        }
        if copiedPreferences { scan.rememberedKeys = keys }
    }

    /// Suggested names follow a corrected issuer or number, and so does the name while it is the first suggestion.
    /// An issuer joins the suggestions only when they had the one read, or none was read.
    private func resuggestNames(from old: DocumentDetails, to details: DocumentDetails) {
        var parts = scan.suggestedParts
        if details.issuer != old.issuer, parts.issuer != nil || old.issuer == nil { parts.issuer = details.issuer }
        if details.number != old.number { parts.number = details.number }
        guard parts != scan.suggestedParts else { return }
        let followsSuggestion = !scan.isNamedByUser && scan.title == scan.suggestions.first
        let names = FileNamer.names(for: parts, date: scan.created)
        scan.suggestedParts = parts
        scan.suggestions = names
        if followsSuggestion, let first = names.first { scan.title = first }
    }

    /// Derives the file name from the name and details, after a change of either.
    public func applyFileName() {
        let old = scan.name
        scan.name = store.availableName(fileName(for: scan.title), for: scan, among: otherScans(), separator: fileNameFormat.separator.character)
        if !old.isEmpty { store.movePDF(from: old, to: scan) }
        save()
    }

    /// Sets the comment as typed, trimmed; a blank one removes it.
    public func setComment(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = trimmed.isEmpty ? nil : trimmed
        guard comment != scan.comment else { return }
        scan.comment = comment
        save()
    }

    /// An archived scan stays archived, and keeps its date, when it is shared afterwards.
    public func markSent(_ method: SendMethod) {
        guard method == .paperless || !scan.isArchived else { return }
        scan.sent = Sent(date: now(), method: method)
        save()
    }

    func setArchiving(_ archiving: Archiving?) {
        scan.archiving = archiving
        save()
    }

    /// Gives the scan to another owner, renamed with its format; the owner is reused for the next documents from the same issuer.
    public func setOwner(_ id: UUID) {
        guard settings.value.hasOwner(id), id != scan.owner?.id || hasDefaultOwner else { return }
        learn(scan.details) { $0.owner = id }
        give(to: ScanOwner(id: id))
    }

    /// Gives the scan to another owner without learning anything, as when its owner is deleted; a scan that got the default owner keeps saying so.
    func assignOwner(_ id: UUID) {
        give(to: ScanOwner(id: id, isDefault: hasDefaultOwner))
    }

    private func give(to owner: ScanOwner) {
        scan.owner = owner
        scan.remembered.remove(.owner)
        nameLikePaperless()
        applyFileName()
    }

    // MARK: Paperless

    /// The correspondents or document types of the owner's Paperless server, once read; nil when the owner is not connected.
    public func paperlessObjects(_ kind: PaperlessObjectKind) -> PaperlessMatcher? {
        paperless(owner, kind)
    }

    /// What archiving the scan adds to the owner's Paperless server: its issuer as a correspondent, its document type; none until the server's objects are read.
    public var newInPaperless: Set<PaperlessObjectKind> {
        var kinds = Set<PaperlessObjectKind>()
        if let issuer = scan.details.issuer, let correspondents = paperless(owner, .correspondent), correspondents.match(issuer, tolerance: scan.issuerTolerance) == nil { kinds.insert(.correspondent) }
        if scan.details.documentType != .other, let documentTypes = paperless(owner, .documentType), documentTypes.match(scan.details.documentType.rawValue) == nil {
            kinds.insert(.documentType)
        }
        return kinds
    }

    /// The document types to pick from: the ones of the owner's Paperless server once read, else the built-in ones and the user's; with the current one, and Other.
    public var documentTypes: [DocumentType] {
        guard let documentTypes = paperless(owner, .documentType) else { return settings.value.documentTypes(keeping: scan.details.documentType) }
        return DocumentType.alphabetical(Array(Set(documentTypes.objects.map { DocumentType($0.name) } + [scan.details.documentType, .other])))
    }

    /// Gives the scan a document type typed by the user: archiving adds it to the owner's Paperless server once its document types are read; otherwise it joins the user's document types.
    public func addDocumentType(_ name: String) {
        let documentType: DocumentType?
        if paperless(owner, .documentType) != nil {
            let name = FileNamer.finalName(name, fallback: "")
            documentType = name.isEmpty ? nil : DocumentType(name)
        } else {
            documentType = settings.addDocumentType(name)
        }
        guard let documentType else { return }
        var details = scan.details
        details.documentType = documentType
        setDetails(details)
    }

    /// The details with the issuer and document type named like the correspondent and document type of the owner's Paperless server they stand for, when there is one.
    private func namedLikePaperless(_ details: DocumentDetails, issuerTolerance: PaperlessMatcher.Tolerance) -> DocumentDetails {
        var details = details
        if let issuer = details.issuer, let name = paperless(owner, .correspondent)?.match(issuer, tolerance: issuerTolerance)?.name { details.issuer = name }
        if details.documentType != .other, let name = paperless(owner, .documentType)?.match(details.documentType.rawValue)?.name, name != DocumentType.other.rawValue {
            details.documentType = DocumentType(name)
        }
        return details
    }

    /// Names the issuer and document type like the owner's Paperless server, as once its objects are read or the owner changed; the suggested names follow.
    /// Returns whether they changed, for the caller to apply the file name.
    @discardableResult
    func nameLikePaperless() -> Bool {
        let details = namedLikePaperless(scan.details, issuerTolerance: scan.issuerTolerance)
        guard details != scan.details else { return false }
        resuggestNames(from: scan.details, to: details)
        scan.details = details
        return true
    }

    /// Makes the PDF unless it is current, once every page and edit is done and after the build in progress; cancelling the caller stops the build at the next page.
    public func buildPDF(delay: Duration = .milliseconds(200)) async {
        guard !scan.pages.isEmpty else {
            pdf = .idle
            return
        }
        guard !hasCurrentPDFOnDisk else { return }
        pdf = .building
        await waitUntilIdle()
        try? await Task.sleep(for: delay)
        while let running = pdfBuild {
            await running.value
            if pdfBuild == running { pdfBuild = nil }
        }
        guard !Task.isCancelled, !hasCurrentPDFOnDisk else { return }
        let build = Task { await makePDF() }
        pdfBuild = build
        await withTaskCancellationHandler { await build.value } onCancel: { build.cancel() }
        if pdfBuild == build { pdfBuild = nil }
    }

    /// Keeps the PDF only while the scan is still as it was made from, even when the build was cancelled after its last page.
    private func makePDF() async {
        let makePDFData = makePDFData, scan = scan, inputs = pdfInputs, url = store.pdfURL(of: scan), gate = processor.gate
        do {
            let data = try await makePDFData(scan)
            guard !isDeleted, pdfInputs == inputs else { return }
            try await gate.finish { try await Self.write(data, to: url) }
            guard !isDeleted, store.pdfURL(of: self.scan) == url else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            guard pdfInputs == inputs else { return }
            pdf = .ready(url: url, size: data.count)
            pdfMadeFrom = inputs
        } catch {
            if !Task.isCancelled { pdf = error.isStorageFull ? .storageFull : .failed }
        }
    }

    @concurrent
    private static func write(_ data: Data, to url: URL) async throws {
        try data.write(to: url, options: .atomic)
    }

    /// Asks for another try of a PDF that could not be made, as when the app is active again, maybe with space freed meanwhile.
    func retryFailedPDF() {
        switch pdf {
        case .failed, .storageFull: pdfAttempt += 1
        default: break
        }
    }

    /// Whether the PDF is made, from the pages and name as they are now.
    public var hasCurrentPDF: Bool {
        if case .ready = pdf { !isBusy && pdfMadeFrom == pdfInputs } else { false }
    }

    /// Whether the current PDF is still there, as Files can delete or rename it.
    private var hasCurrentPDFOnDisk: Bool {
        guard hasCurrentPDF, case .ready(let url, _) = pdf else { return false }
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Makes the PDF once every page and edit is done, unless the one already made is current; called before sending.
    public func preparePDF() async {
        await waitUntilIdle()
        await buildPDF(delay: .zero)
    }

    /// Deletes the scan, or with `keepingFiles` takes it out of the app with its folder kept hidden; pages still being processed are dropped when they finish, then their files are deleted too.
    public func delete(keepingFiles: Bool = false) {
        isDeleted = true
        pdfBuild?.cancel()
        if keepingFiles { store.keep(scan, at: now()) } else { store.delete(scan) }
        let store = store, scan = scan, previous = queue
        queue = Task {
            await previous?.value
            store.delete(scan)
        }
    }

    /// Deletes the scan for good once the work queued before is done, its files away from the main actor.
    func deleteFilesInBackground() async {
        isDeleted = true
        pdfBuild?.cancel()
        await queue?.value
        let store = store, scan = scan
        await Task.detached { store.delete(scan) }.value
    }

    public func dismissFailure() { failure = nil }

    /// Sets the issuer or the number as typed: trimmed, removed when blank.
    public func setDetail(_ detail: WritableKeyPath<DocumentDetails, String?>, to text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        var details = scan.details
        details[keyPath: detail] = trimmed.isEmpty ? nil : trimmed
        setDetails(details)
    }

    private func deleteStoredScan() {
        store.delete(scan)
        didDeleteStoredScan?(id)
    }

    @discardableResult
    private func save() -> Bool {
        guard !isEmpty, !isDeleted else { return false }
        do {
            try saveScan(scan)
            didSave?(scan)
            return true
        } catch {
            fail("The scan could not be saved", because: error)
            return false
        }
    }

    /// Says when the iPhone storage is full, as freeing space is then what helps.
    private func fail(_ message: String, because error: any Error) {
        failure = error.isStorageFull ? "\(message): the iPhone storage is full." : "\(message)."
    }
}

private extension ScanPage {
    /// The page without what its reading told, which does not change the PDF.
    var unread: Self {
        var page = self
        page.reading = nil
        return page
    }
}
