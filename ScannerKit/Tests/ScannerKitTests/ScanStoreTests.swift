import Foundation
import ScannerKit
import ScannerKitTesting
import Testing

final class ScanStoreTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "ScanStoreTests-\(UUID().uuidString)")
    lazy var store = ScanStore(scansDirectory: root.appending(path: "Scans"), documentsDirectory: root.appending(path: "Documents"), keptDirectory: root.appending(path: "Kept Scans"))

    init() throws {
        try FileManager.default.createDirectory(at: root.appending(path: "Documents"), withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func savesAndLoadsScansNewestFirst() throws {
        var old = Scan(created: Date(timeIntervalSinceNow: -100), name: "Old")
        old.pages = [ScanPage(quad: nil, analysis: .sample)]
        let new = Scan(name: "New")
        try store.save(old)
        try store.save(new)
        #expect(store.all().map(\.name) == ["New", "Old"])
        #expect(store.all().last?.pages == old.pages)
    }

    @Test func keepsObservedIssuerEvidenceApartFromTheEditedIssuerWhenReloaded() throws {
        var scan = Scan(created: Date(timeIntervalSince1970: 1_800_000_000), name: "Harbor Point invoice")
        scan.issuerKeys = IssuerKeys(evidence: ["northwindlabs.example", "123456789"], issuer: "NorthwindLabs", layoutIssuer: "Harbor Point", isKnown: true)
        scan.details = DocumentDetails(documentType: .invoice, issuer: "Harbor Point")
        scan.areDetailsEditedByUser = true
        try store.save(scan)

        #expect(store.all() == [scan])
    }

    @Test func keepsAScanWhoseFileCannotBeReadForNow() throws {
        let scan = Scan(name: "Locked")
        try store.save(scan)
        let json = store.directory(of: scan.id).appending(path: "scan.json")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: json.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: json.path(percentEncoded: false)) }

        store.deleteUnreadableScans(keeping: [])
        #expect(FileManager.default.fileExists(atPath: json.path(percentEncoded: false)))
    }

    @Test func deletesTheScansItCannotOpenWithTheirPDF() throws {
        let readable = Scan(name: "Water bill")
        try store.save(readable)
        try Data("%PDF".utf8).write(to: store.pdfURL(of: readable))
        let olderFormat = try saveInOlderFormat(Scan(name: "Invoice"))
        let olderFormatSharingAName = try saveInOlderFormat(Scan(name: "water bill"))
        let corrupt = UUID()
        try store.savePhoto(Data(count: 10), scanID: corrupt, pageID: UUID())
        try Data("{".utf8).write(to: store.directory(of: corrupt).appending(path: "scan.json"))
        let unsaved = UUID()
        try store.savePhoto(Data(count: 10), scanID: unsaved, pageID: UUID())
        let kept = UUID()
        try store.savePhoto(Data(count: 10), scanID: kept, pageID: UUID())

        store.deleteUnreadableScans(keeping: [kept])
        #expect(store.all().map(\.id) == [readable.id])
        #expect(exists(store.pdfURL(of: readable)))
        #expect(!exists(store.pdfURL(of: olderFormat)))
        #expect(!exists(store.directory(of: olderFormat.id)))
        #expect(!exists(store.directory(of: olderFormatSharingAName.id)))
        #expect(!exists(store.directory(of: corrupt)))
        #expect(!exists(store.directory(of: unsaved)))
        #expect(exists(store.directory(of: kept)))
    }

    private func saveInOlderFormat(_ scan: Scan) throws -> Scan {
        try store.save(scan)
        try Data("%PDF".utf8).write(to: store.pdfURL(of: scan))
        let json = store.directory(of: scan.id).appending(path: "scan.json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])
        object["title"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: json)
        return scan
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func sizesTheFoldersAndPDFsOfTheScansGivenAndTheKeptFolders() throws {
        let sent = Scan(name: "Bill"), notSent = Scan(name: "Letter")
        #expect(store.size(of: [sent]) == 0)
        for scan in [sent, notSent] {
            try store.save(scan)
            try Data(count: 100_000).write(to: store.photoURL(scanID: scan.id, pageID: UUID()))
        }
        let withFolder = store.size(of: [sent])
        #expect(withFolder >= 100_000)
        #expect(withFolder < 200_000)

        try Data(count: 50_000).write(to: store.pdfURL(of: sent))
        try Data(count: 1_000_000).write(to: root.appending(path: "Documents/Other.pdf"))
        let withPDF = store.size(of: [sent])
        #expect(withPDF >= withFolder + 50_000)
        #expect(withPDF < withFolder + 1_000_000)

        store.keep(sent, at: Date())
        #expect(store.size(of: []) >= withFolder)
        #expect(store.size(of: []) < withPDF)
    }

    @Test func sizesOneScanFromItsFolderAndItsPDF() throws {
        let bill = Scan(name: "Bill"), letter = Scan(name: "Letter")
        #expect(store.size(of: bill) == 0)
        for scan in [bill, letter] {
            try store.save(scan)
            try Data(count: 100_000).write(to: store.photoURL(scanID: scan.id, pageID: UUID()))
        }
        let withFolder = store.size(of: bill)
        #expect(withFolder >= 100_000)
        #expect(withFolder < 200_000)

        try Data(count: 50_000).write(to: store.pdfURL(of: bill))
        try Data(count: 1_000_000).write(to: store.pdfURL(of: letter))
        #expect(store.size(of: bill) >= withFolder + 50_000)
        #expect(store.size(of: bill) < withFolder + 1_000_000)
        #expect(store.size(of: [bill, letter]) == store.size(of: bill) + store.size(of: letter))
    }

    @Test func sizesThePDFAsItIsSent() throws {
        let bill = Scan(name: "Bill")
        #expect(store.pdfSize(of: bill) == nil)
        try Data(count: 50_000).write(to: store.pdfURL(of: bill))
        #expect(store.pdfSize(of: bill) == 50_000)
    }

    @Test func picksAnAvailableName() throws {
        let scans = [Scan(name: "Invoice")]
        try Data().write(to: root.appending(path: "Documents/Receipt.pdf"))
        try Data().write(to: root.appending(path: "Documents/Lumen invoice.pdf"))
        let scan = Scan(name: "Scan")
        #expect(store.availableName("Lumen invoice", for: scan, among: scans) == "Lumen invoice 2")
        #expect(store.availableName("Invoice", for: scan, among: scans) == "Invoice 2")
        #expect(store.availableName("invoice", for: scan, among: scans) == "invoice 2")
        #expect(store.availableName("Receipt", for: scan, among: scans) == "Receipt 2")
        #expect(store.availableName("Letter", for: scan, among: scans) == "Letter")
        #expect(store.availableName("Invoice", for: scan, among: scans, separator: "-") == "Invoice-2")
    }

    @Test func handlesNamesAndFoldersWithSpaces() throws {
        let store = ScanStore(scansDirectory: root.appending(path: "Application Support/Scans"), documentsDirectory: root.appending(path: "Documents"), keptDirectory: root.appending(path: "Application Support/Kept Scans"))
        var scan = Scan(name: "Lumen invoice")
        try store.save(scan)
        try Data("%PDF".utf8).write(to: store.pdfURL(of: scan))
        #expect(store.availableName("Lumen invoice", for: Scan(name: "Other"), among: [scan]) == "Lumen invoice 2")
        scan.name = "Lumen invoice November"
        store.movePDF(from: "Lumen invoice", to: scan)
        #expect(FileManager.default.fileExists(atPath: store.pdfURL(of: scan).path(percentEncoded: false)))
        #expect(store.all().count == 1)
    }

    @Test func keepsItsOwnName() throws {
        let scan = Scan(name: "Invoice")
        try store.save(scan)
        try Data().write(to: store.pdfURL(of: scan))
        #expect(store.availableName("Invoice", for: scan, among: [scan]) == "Invoice")
    }

    @Test func movesThePDFWhenRenamed() throws {
        var scan = Scan(name: "Scan")
        try Data("%PDF".utf8).write(to: store.pdfURL(of: scan))
        scan.name = "Invoice"
        store.movePDF(from: "Scan", to: scan)
        #expect(FileManager.default.fileExists(atPath: store.pdfURL(of: scan).path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Documents/Scan.pdf").path(percentEncoded: false)))
    }

    @Test func deletesThePDFItCannotMoveRatherThanLeaveItUnderItsOldName() throws {
        var scan = Scan(name: "Scan")
        try Data("%PDF".utf8).write(to: store.pdfURL(of: scan))
        scan.name = "Invoice"
        let locked = store.pdfURL(of: scan).path(percentEncoded: false)
        try Data().write(to: store.pdfURL(of: scan))
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked) }

        store.movePDF(from: "Scan", to: scan)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "Documents/Scan.pdf").path(percentEncoded: false)))
    }
}
