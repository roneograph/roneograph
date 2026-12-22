import CoreGraphics
import Foundation
import NaturalLanguage

/// Reads the details of a document from the text of its first page, with rules only: the same page always gives the same details.
public struct DocumentDetector: Sendable {
    /// Reads 03/04/2026 as March 4 instead of April 3 on a page that tells nothing of how it writes dates.
    public var monthFirst: Bool
    /// The user's time zone: a printed date is kept as that day there, as dates are shown and named.
    public var timeZone: TimeZone

    public init(monthFirst: Bool = Locale.current.region == .unitedStates, timeZone: TimeZone = .current) {
        self.monthFirst = monthFirst
        self.timeZone = timeZone
    }

    /// `owners` tells the owner the page is addressed to; the lines with an owner's name or address are never taken as the issuer.
    /// `aspectRatio` is the width over the height of the page, when known: narrow pages are often receipts.
    /// `knownIssuers` are the names of issuers the user already has; one the page clearly shows is its issuer.
    /// `scanned` is when the page was scanned, when known: it tells how a page that tells nothing else writes its dates.
    public func detect(lines: [TextLine], owners: OwnerMatcher = OwnerMatcher(), aspectRatio: CGFloat? = nil, knownIssuers: KnownIssuers = KnownIssuers(), scanned: Date? = nil) -> DetectedDocument {
        let match = owners.match(lines)
        let page = Page(lines: lines, ownerLines: match.ownerLines)
        let kind = Self.kind(of: page, aspectRatio: aspectRatio)
        let type = Self.type(in: page, kind: kind)
        let evidence = IssuerEvidence(page: page)
        let candidates = Self.issuerCandidates(in: page, kind: kind, evidence: evidence)
        let detectedIssuer = Self.issuer(among: candidates, page: page, evidence: evidence)
        let issuer = knownIssuers.issuer(on: page, detected: detectedIssuer)
        let details = DocumentDetails(
            documentType: kind.documentType,
            issuer: issuer,
            date: date(in: page, scanned: scanned),
            number: Self.number(in: page, kind: kind)
        )
        let keys = IssuerKeys(
            evidence: evidence.keys(for: issuer),
            issuer: issuer,
            layoutIssuer: detectedIssuer.flatMap { Self.nameKey($0) == issuer.map(Self.nameKey) ? nil : $0 },
            isKnown: issuer.map(knownIssuers.contains) ?? false
        )
        return DetectedDocument(
            details: details,
            parts: SuggestedParts(type: type?.word, issuer: type?.isHeading == true ? nil : issuer, number: details.number),
            keys: keys,
            owner: match.owner
        )
    }

    /// The folded words of an issuer's name, by which what the user corrected for it is found.
    static func nameKey(_ text: String) -> String {
        folded(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func folded<S: StringProtocol>(_ word: S) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "#°º")))
    }

    // MARK: Page

    struct Token {
        var text: Substring
        /// Folded, without surrounding punctuation; number markers such as nº, no, nr or # all become "n°".
        var key: String

        static let markers: Set<String> = ["n°", "nº", "no", "n", "nr", "nro", "num", "#", "n.º", "n.°"]

        init(_ text: Substring) {
            self.text = text
            let key = DocumentDetector.folded(text.replacing("’", with: "'"))
            self.key = Self.markers.contains(key) ? "n°" : key
        }

        var undottedKey: String { key.replacing(".", with: "") }
    }

    enum Role {
        case plain
        case recipient
        case amountRow
        /// The titles stacked under a name such as "Docteur Camille Arnaud".
        case credential
    }

    struct Line {
        var text: String
        var frame: CGRect
        var confidence: Float
        var tokens: [Token]
        /// Folded text, for dates.
        var folded: String
        var isOwn: Bool
        var role = Role.plain

        var isOnTheIssuerSide: Bool { !isOwn && role != .recipient && role != .amountRow }
        var mayNameTheIssuer: Bool { isOnTheIssuerSide && role != .credential }

        var words: [Token] { tokens.filter { !$0.key.isEmpty } }
        var firstWordIndex: Int { tokens.firstIndex { !$0.key.isEmpty } ?? 0 }
        var startsWithProfessionalTitle: Bool { words.first.map(DocumentDetector.isProfessionalTitle) == true }
    }

    /// Lines read as one, as tall as the tallest so it is not more prominent than its parts.
    /// A logo cut with a hyphen, as "KRAFTWERKE-" over "lindau", loses the hyphen, and each part is calmed down: "Kraftwerke Lindau".
    private static func joined(_ lines: [Line]) -> Line {
        let minX = lines.map(\.frame.minX).min() ?? 0
        let maxX = lines.map(\.frame.maxX).max() ?? 0
        let isHyphenated = lines.dropLast().contains { $0.text.hasSuffix("-") }
        let texts = lines.map { line in
            guard isHyphenated else { return line.text }
            let text = line.text.hasSuffix("-") ? String(line.text.dropLast()) : line.text
            return titleCased(text.split(whereSeparator: \.isWhitespace).map(String.init))
        }
        return Line(
            text: texts.joined(separator: " "),
            frame: CGRect(x: minX, y: lines[0].frame.minY, width: maxX - minX, height: lines.map(\.frame.height).max() ?? 0),
            confidence: lines.map(\.confidence).min() ?? 0,
            tokens: isHyphenated ? texts.joined(separator: " ").split(whereSeparator: \.isWhitespace).map(Token.init) : lines.flatMap(\.tokens),
            folded: lines.map(\.folded).joined(separator: " "),
            isOwn: lines.contains(where: \.isOwn),
            role: lines.first { $0.role != .plain }?.role ?? .plain
        )
    }

    struct Page {
        var lines: [Line]
        /// The usual height of a line of body text.
        var bodyHeight: CGFloat

        /// `ownerLines` are the indices of the lines with an owner's name or address.
        init(lines: [TextLine], ownerLines: Set<Int>) {
            self.lines = lines.enumerated().sorted { ($0.element.frame.minY, $0.element.frame.minX) < ($1.element.frame.minY, $1.element.frame.minX) }.map { index, line in
                Line(
                    text: line.text,
                    frame: line.frame,
                    confidence: line.confidence,
                    tokens: Self.separatingColons(line.text).split(whereSeparator: \.isWhitespace).map(Token.init),
                    folded: line.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacing("’", with: "'"),
                    isOwn: ownerLines.contains(index)
                )
            }
            let heights = lines.map(\.frame.height).sorted()
            bodyHeight = heights.isEmpty ? 0.01 : heights[heights.count / 2]
            let roles: [(Role, Set<Int>)] = [
                (.credential, DocumentDetector.credentialLines(of: self)),
                (.amountRow, DocumentDetector.amountLabels(of: self)),
                (.recipient, DocumentDetector.recipientLines(of: self)),
            ]
            for (role, indices) in roles {
                for index in indices { self.lines[index].role = role }
            }
        }

        /// "N°:FA-1" becomes "N° : FA-1" and "#30047" becomes "# 30047", so labels, markers and values stay apart; times such as 18:42 are kept.
        static func separatingColons(_ text: String) -> String {
            var result = ""
            var previous: Character?
            var beforePrevious: Character?
            for character in text {
                if character == ":", let previous, !previous.isNumber {
                    result += " : "
                } else if character.isNumber, previous == "#", beforePrevious?.isWhitespace ?? true {
                    result += " \(character)"
                } else {
                    result.append(character)
                }
                beforePrevious = previous
                previous = character
            }
            return result
        }

        /// The line right under a short line, starting at the same place, as in boxed forms.
        func line(under line: Line) -> Line? {
            lines.first { other in
                other.frame.minY > line.frame.midY && other.frame.minY - line.frame.maxY < line.frame.height * 1.5 && abs(other.frame.minX - line.frame.minX) < 0.02
            }
        }

        /// The line right over another one and across it, as the header of a column.
        func line(over line: Line) -> Line? {
            lines.last { other in
                other.frame.maxY < line.frame.midY && line.frame.minY - other.frame.maxY < other.frame.height * 1.5
                    && other.frame.minX < line.frame.maxX && other.frame.maxX > line.frame.minX
            }
        }

        func isLarge(_ line: Line) -> Bool {
            line.frame.height >= bodyHeight * 1.4
        }

        /// The nearest line on the same row, to the left or to the right.
        func neighbor(of line: Line, toTheRight: Bool) -> Line? {
            lines.filter { other in
                abs(other.frame.midY - line.frame.midY) < max(other.frame.height, line.frame.height) * 0.5
                    && (toTheRight ? other.frame.minX >= line.frame.maxX - 0.01 : other.frame.maxX <= line.frame.minX + 0.01)
            }.min { abs($0.frame.minX - line.frame.minX) < abs($1.frame.minX - line.frame.minX) }
        }
    }

    // MARK: Phrases

    struct Phrase: Sendable {
        var tokens: [String]
        /// The first token may end a longer word.
        var isSuffix: Bool
        var isAnchored: Bool

        init(_ text: String) {
            var text = Substring(text)
            isAnchored = text.hasPrefix("^")
            if isAnchored { text = text.dropFirst() }
            isSuffix = text.hasPrefix("*")
            if isSuffix { text = text.dropFirst() }
            tokens = text.split(whereSeparator: \.isWhitespace).map { Token($0).key }
        }

        func matches(_ tokens: [Token], at index: Int) -> Bool {
            guard index + self.tokens.count <= tokens.count else { return false }
            for (offset, key) in self.tokens.enumerated() {
                let candidate = tokens[index + offset].key
                if offset == 0 && isSuffix ? !(candidate.hasSuffix(key) && candidate.count > key.count) : candidate != key { return false }
            }
            return true
        }
    }

    /// Phrases indexed by their first word, longer phrases first and exact words before word endings.
    struct Phrases<Tag: Sendable>: Sendable {
        private var byFirstWord: [String: [(phrase: Phrase, tag: Tag, rank: Int)]] = [:]
        private var suffixes: [(phrase: Phrase, tag: Tag, rank: Int)] = []

        init(_ phrases: [(Phrase, Tag)]) {
            let ranked = phrases.enumerated().sorted { a, b in
                (a.element.0.tokens.count, a.element.0.isSuffix ? 0 : 1, a.element.0.tokens.joined().count, -a.offset)
                    > (b.element.0.tokens.count, b.element.0.isSuffix ? 0 : 1, b.element.0.tokens.joined().count, -b.offset)
            }.map(\.element)
            for (rank, (phrase, tag)) in ranked.enumerated() {
                if phrase.isSuffix {
                    suffixes.append((phrase, tag, rank))
                } else if let first = phrase.tokens.first {
                    byFirstWord[first, default: []].append((phrase, tag, rank))
                }
            }
        }

        /// Where each phrase was found on a line, longer phrases first: "attestation d'assurance" hides "attestation".
        func matches(in line: Line) -> [(range: Range<Int>, tag: Tag)] {
            let firstWord = line.firstWordIndex
            var candidates: [(range: Range<Int>, tag: Tag, rank: Int)] = []
            for (index, token) in line.tokens.enumerated() where !token.key.isEmpty {
                let possible = (byFirstWord[token.key] ?? []) + suffixes.filter { token.key.hasSuffix($0.phrase.tokens[0]) }
                for (phrase, tag, rank) in possible where (!phrase.isAnchored || index == firstWord) && phrase.matches(line.tokens, at: index) {
                    candidates.append((index..<(index + phrase.tokens.count), tag, rank))
                }
            }
            var found: [(range: Range<Int>, tag: Tag)] = []
            for candidate in candidates.sorted(by: { $0.rank < $1.rank }) where !found.contains(where: { $0.range.overlaps(candidate.range) }) {
                found.append((candidate.range, candidate.tag))
            }
            return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
        }
    }

    // MARK: Document type

    enum Evidence: Sendable {
        case title(weight: Double), label, letter
    }

    struct Clue: Sendable {
        var documentType: DocumentType?
        var evidence: Evidence
        /// Also found in the names of organizations, such as "Assurances".
        var isInNames = false
        var phrase: Int
    }

    private static let clues: Phrases<Clue> = {
        var phrases: [(Phrase, Clue)] = []
        for entry in DocumentVocabulary.entries {
            for title in entry.titles { phrases.append((Phrase(title), Clue(documentType: entry.documentType, evidence: .title(weight: 3), phrase: phrases.count))) }
            for title in entry.weakTitles { phrases.append((Phrase(title), Clue(documentType: entry.documentType, evidence: .title(weight: 2), phrase: phrases.count))) }
            for word in entry.nameWords { phrases.append((Phrase(word), Clue(documentType: entry.documentType, evidence: .title(weight: 2), isInNames: true, phrase: phrases.count))) }
            for label in entry.labels { phrases.append((Phrase(label), Clue(documentType: entry.documentType, evidence: .label, phrase: phrases.count))) }
        }
        for phrase in DocumentVocabulary.letter { phrases.append((Phrase(phrase), Clue(documentType: .letter, evidence: .letter, phrase: phrases.count))) }
        return Phrases(phrases)
    }()

    struct Kind {
        var documentType: DocumentType
        /// The clues found on each line.
        var clues: [[(range: Range<Int>, tag: Clue)]]
    }

    static let threshold = 3.0

    /// Scores every document type over the page: titles weigh more than labels, more so in big letters near the top.
    static func kind(of page: Page, aspectRatio: CGFloat?) -> Kind {
        let found = page.lines.map(clues.matches)
        var best: [Int: (documentType: DocumentType, weight: Double)] = [:]
        for (line, matches) in zip(page.lines, found) {
            for match in matches {
                guard let documentType = match.tag.documentType else { continue }
                let weight = Self.weight(of: match.tag.evidence, on: line, page: page)
                if weight > best[match.tag.phrase]?.weight ?? 0 { best[match.tag.phrase] = (documentType, weight) }
            }
        }
        var scores: [DocumentType: Double] = [:]
        for (_, (documentType, weight)) in best.sorted(by: { $0.key < $1.key }) { scores[documentType, default: 0] += weight }
        // Photos of A4 and Letter pages measure 0.68 or more: anything narrower is more likely a till roll.
        if let aspectRatio, aspectRatio < 0.65 { scores[.receipt, default: 0] += aspectRatio < 0.5 ? 2 : 1 }

        let ranked = DocumentType.builtIn.filter { $0 != .letter && $0 != .other }.map { ($0, scores[$0] ?? 0) }
        let winner = ranked.max { $0.1 < $1.1 }
        let documentType: DocumentType = if let winner, winner.1 >= threshold { winner.0 } else if scores[.letter] ?? 0 >= threshold { .letter } else { .other }
        return Kind(documentType: documentType, clues: found)
    }

    private static func weight(of evidence: Evidence, on line: Line, page: Page) -> Double {
        switch evidence {
        case .label: 1
        case .letter: 2
        case let .title(weight) where isTitleLike(line, on: page): weight * (page.isLarge(line) ? 2 : 1) * (line.frame.minY < 0.4 ? 1.5 : 1)
        case .title: 1
        }
    }

    /// A short line that is not an item of a list nor the end of a sentence wrapped from the line above.
    static func isTitleLike(_ line: Line, on page: Page) -> Bool {
        let first = line.tokens.first.map { String($0.text) } ?? ""
        let isWrapped = line.text.first?.isLowercase == true && page.lines.contains { isRightUnder(line, $0) }
        return line.words.count <= 7 && !["-", "•", "–", "*", "·"].contains(first) && !isWrapped
    }

    /// The name over an address names someone, even when it says what kind of sender it is: never the type of the document.
    static func isOverAnAddress(_ line: Line, on page: Page) -> Bool {
        page.lines.contains { isRightUnder($0, line) && isAddress($0) }
    }

    /// A name set right over the number and street, as "Juniper Avenue Bakery" over "482 W Juniper Ave", even when it reads like a street.
    private static func isOverAStreet(_ line: Line, on page: Page) -> Bool {
        page.lines.contains { isRightUnder($0, line) && $0.text.first?.isNumber == true && $0.words.contains { DocumentVocabulary.streetWords.contains($0.undottedKey) } }
    }

    /// A street or a postcode and city: "12 rue des Lilas", "75011 PARIS", "Bramford BR4 7QT".
    static func isAddress(_ line: Line) -> Bool {
        let text = line.text
        return line.words.contains { DocumentVocabulary.streetWords.contains($0.undottedKey) }
            || postcode.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            || text.wholeMatch(of: /(?:[A-Z]-?)?\d{4,5} \p{L}.*/) != nil
    }

    // MARK: Type

    struct TypeTitle {
        var word: String
        var isHeading: Bool
    }

    /// The title that gave the document type, or the whole heading it starts.
    static func type(in page: Page, kind: Kind) -> TypeTitle? {
        var best: (type: TypeTitle, weight: Double)?
        for (line, clues) in zip(page.lines, kind.clues) where isTitleLike(line, on: page) && !isOverAnAddress(line, on: page) {
            for match in clues {
                guard isTitle(match.tag, of: kind.documentType) else { continue }
                let weight = match.tag.documentType == nil ? 1 : Self.weight(of: match.tag.evidence, on: line, page: page)
                guard weight > best?.weight ?? 0 else { continue }
                let words = line.text.split(whereSeparator: \.isWhitespace).map(String.init)
                let isHeading = match.range.lowerBound == line.firstWordIndex && (2...6).contains(words.count) && !line.text.contains(where: \.isNumber) && !line.text.contains(":")
                let word: String
                if isHeading {
                    word = titleCased(words, capitalizeAll: false).trimmingCharacters(in: .punctuationCharacters)
                } else {
                    let text = line.tokens[match.range].map(\.text).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
                    word = text.prefix(1).uppercased() + text.dropFirst().lowercased()
                }
                best = (TypeTitle(word: word, isHeading: isHeading), weight)
            }
        }
        return best?.type
    }

    /// A title of the document type, or a generic title such as "Order" on a page without document type.
    static func isTitle(_ clue: Clue, of documentType: DocumentType) -> Bool {
        guard case .title = clue.evidence else { return false }
        return clue.documentType == documentType || (clue.documentType == nil && [.other, .letter].contains(documentType))
    }

    private static let smallWords: Set<String> = ["de", "du", "des", "la", "le", "les", "et", "of", "the", "and", "for", "von", "der", "und", "di", "del", "della", "delle", "y", "il"]

    private static let elisions: Set<String> = ["d", "l", "qu", "dell", "all", "dall", "nell", "sull"]

    /// Calms down text in capitals: "OFFICE DU TOURISME" becomes "Office du Tourisme", or "Office du tourisme" without `capitalizeAll`; text in lowercase gets capitals too.
    /// An elided article stays small, so "CAISSE D'ÉPARGNE" becomes "Caisse d'Épargne".
    static func titleCased(_ words: [String], capitalizeAll: Bool = true) -> String {
        let letters = words.joined().filter(\.isLetter)
        guard letters.allSatisfy(\.isUppercase) || letters.allSatisfy(\.isLowercase) else { return words.joined(separator: " ") }
        func cased(_ word: Substring, first: Bool) -> String {
            let lower = word.lowercased()
            return first || (capitalizeAll && !smallWords.contains(lower)) ? lower.prefix(1).uppercased() + lower.dropFirst() : lower
        }
        return words.enumerated().map { index, word in
            if let apostrophe = word.firstIndex(where: { "'’".contains($0) }), elisions.contains(word[..<apostrophe].lowercased()), apostrophe != word.indices.last {
                let rest = word[word.index(after: apostrophe)...]
                return (index == 0 ? cased(word[..<apostrophe], first: true) : word[..<apostrophe].lowercased()) + String(word[apostrophe]) + cased(rest, first: false)
            }
            return cased(word[...], first: index == 0)
        }.joined(separator: " ")
    }

    // MARK: Number

    private static let numberLabels: [DocumentType?: Phrases<Bool>] = Dictionary(
        uniqueKeysWithValues: DocumentVocabulary.entries.map { ($0.documentType, Phrases($0.numberLabels.map { (Phrase($0), true) })) }
    )

    private static let weakNumberLabels: [DocumentType?: Phrases<Bool>] = Dictionary(
        uniqueKeysWithValues: DocumentVocabulary.entries.map { ($0.documentType, Phrases($0.weakNumberLabels.map { (Phrase($0), true) })) }
    )

    private static let allNumberLabels = Phrases(DocumentVocabulary.entries.flatMap(\.numberLabels).map { (Phrase($0), true) })

    /// The reference next to a label of the document type (of any document type for letters and other documents), after the title,
    /// next to another reference above the amounts, as the order number of a receipt, or next to a customer or file reference.
    static func number(in page: Page, kind: Kind) -> String? {
        let labels = [.letter, .other].contains(kind.documentType) ? allNumberLabels : numberLabels[kind.documentType] ?? Phrases([])
        for line in page.lines where !line.isOwn {
            for match in labels.matches(in: line) {
                if let value = value(after: match.range.upperBound, in: line, page: page) { return value }
            }
        }
        for (line, clues) in zip(page.lines, kind.clues) where isTitleLike(line, on: page) {
            for match in clues where isTitle(match.tag, of: kind.documentType) {
                if let value = value(after: match.range.upperBound, in: line, page: page, sameLineOnly: true) { return value }
            }
        }
        let amountsTop = page.lines.filter { $0.role == .amountRow || isAmount($0.text) }.map(\.frame.minY).min() ?? 1
        for line in page.lines where !line.isOwn && line.frame.maxY <= amountsTop {
            for match in (weakNumberLabels[kind.documentType] ?? Phrases([])).matches(in: line) {
                if let value = value(after: match.range.upperBound, in: line, page: page), !isAmount(value) { return value }
            }
        }
        for line in page.lines where !line.isOwn {
            for match in (numberLabels[nil] ?? Phrases([])).matches(in: line) {
                if let value = value(after: match.range.upperBound, in: line, page: page) { return value }
            }
        }
        return nil
    }

    private static let skippedBeforeValue: Set<String> = ["", "n°", "de", "du", "d'", "number", "numero", "nummer", "nr", "del", "di"]

    private static func value(after index: Int, in line: Line, page: Page, sameLineOnly: Bool = false) -> String? {
        var tokens = line.tokens[index...].drop { skippedBeforeValue.contains($0.key) }
        var isWholeLine = false
        if tokens.isEmpty, !sameLineOnly {
            if let next = page.neighbor(of: line, toTheRight: true) {
                tokens = next.tokens[...].drop { skippedBeforeValue.contains($0.key) }
            } else if let under = page.line(under: line) {
                tokens = under.tokens[...]
                isWholeLine = true
            }
        }
        var parts: [String] = []
        for token in tokens {
            var text = token.text.trimmingCharacters(in: CharacterSet(charactersIn: ",;.:()"))
            if parts.isEmpty && text.hasPrefix("#") { text.removeFirst() }
            guard text.contains(where: \.isNumber), text.first?.isLetter == true || text.first?.isNumber == true,
                  text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/-._".contains($0)) }), !isDate(text) else { break }
            parts.append(text)
        }
        if isWholeLine && parts.count < tokens.count { return nil }
        let value = parts.joined(separator: " ")
        let isYear = value.count == 4 && Int(value).map { (1990...2100).contains($0) } == true
        return value.filter { $0.isLetter || $0.isNumber }.count >= 3 && !isYear ? value : nil
    }

    private static func isDate(_ text: String) -> Bool {
        !dateMatches(in: text, monthFirst: false, timeZone: .gmt).isEmpty
    }

    // MARK: Issuer

    /// Name-like lines in the header that may name the issuer, as neither an owner, a recipient, a row of amounts nor a label alone or with a number, as "Tavolo 4".
    /// An uncertain reading, as of a logo, counts only when something else on the page confirms it.
    /// A known issuer such as "Finances publiques" counts anywhere in the header; a state emblem such as "République française" never does.
    static func issuerCandidates(in page: Page, kind: Kind, evidence: IssuerEvidence) -> [Line] {
        let clues = kind.clues
        return joiningContinuations(of: page).filter { indices, line in
            if !line.mayNameTheIssuer { return false }
            let text = line.text.trimmingCharacters(in: .whitespaces)
            let letters = text.filter(\.isLetter).count
            let digits = text.filter(\.isNumber).count
            let isKnownName = indices.contains { index in clues[index].contains { $0.tag.isInNames } }
            if emblems.contains(Self.letters(text)) { return false }
            let inHeader = (line.frame.minY < 0.3 && (line.frame.minX < 0.5 || isKnownName)) || (line.frame.minY < 0.12 && page.isLarge(line))
            guard inHeader, line.confidence > 0.5 || (line.confidence >= 0.5 && isCredible(line, on: page, kind: kind, evidence: evidence)), (3...60).contains(text.count), line.words.count <= 8, Double(letters) >= Double(text.count) * 0.6, digits <= 2,
                  !(text.first?.isNumber ?? false), !text.contains("@"), !text.contains(":"), !text.lowercased().contains("www."), IssuerEvidence.domains(in: text).isEmpty,
                  !line.words.isEmpty else { return false }
            if line.words.allSatisfy({ DocumentVocabulary.authorPrepositions.contains($0.key) }) { return false }
            if startsLikeRecipient(line) || isGreeting(line, on: page) || startsWithConnector(line) || addressesTheReader(line) { return false }
            if isHeadingOrLabel(line) && !isCompanyName(line, evidence: evidence) || continuesALabel(line, on: page) || namesAProduct(line, on: page) { return false }
            if goesOnInTheRow(line, on: page) { return false }
            let name = issuerName(of: line)
            if isAddress(line) && !page.isLarge(line) && !isOverAStreet(line, on: page) || name.isEmpty || isGeneric(name) { return false }
            return !indices.contains { index in
                clues[index].contains { match in
                    switch match.tag.evidence {
                    case .title: !match.tag.isInNames
                    case .letter: true
                    case .label: page.lines[index].tokens.indices.allSatisfy { match.range.contains($0) || !page.lines[index].tokens[$0].key.contains(where: \.isLetter) }
                    }
                }
            }
        }.map(\.line)
    }

    private static let emblems = Set(DocumentVocabulary.emblems.map(letters))

    /// "Patient report", "Suivi de compte", "N° de ligne", "Départ / Arrivée": a heading, a label or column headers.
    /// A heading starts or ends with the word that tells what it is; inside a name, as in "Corvane Price Solicitors", such a word is only a name.
    private static func isHeadingOrLabel(_ line: Line) -> Bool {
        if line.tokens.contains(where: { $0.key.hasPrefix("n°") || $0.text == "/" }) { return true }
        let words = line.words.map { $0.undottedKey.split(separator: "'", maxSplits: 1).last.map(String.init) ?? "" }
        return [words.first, words.last].contains { $0.map(DocumentVocabulary.headingWords.contains) == true }
    }

    /// "personnalisé" under "Montant": the end of a label wrapped on two lines.
    private static func continuesALabel(_ line: Line, on page: Page) -> Bool {
        line.text.first?.isLowercase == true && page.lines.contains { isRightUnder(line, $0) && isHeadingOrLabel($0) }
    }

    /// "Ornella Retraite Individuelle" under "Références à rappeler" or over "Contrat n° 58260413": the product the reader holds, not who issues it.
    private static func namesAProduct(_ line: Line, on page: Page) -> Bool {
        page.lines.contains { other in
            let isReferencesHeading = other.words.count <= 4 && !other.text.contains(where: \.isNumber) && other.words.contains { DocumentVocabulary.referenceWords.contains($0.key) }
            let isUnderReferences = isReferencesHeading && !page.isLarge(line) && line.frame.minY > other.frame.midY && line.frame.minY - other.frame.maxY < other.frame.height * 1.5
            let isContractNumber = [DocumentType.contract, .insurance].contains { numberLabels[$0]?.matches(in: other).isEmpty == false }
            return isUnderReferences || (page.line(over: other)?.frame == line.frame && isContractNumber)
        }
    }

    /// "Commune" before "de" and "rattachement :" on its row: the start of a phrase in one size cut into words by wide spacing, as in a monospaced font.
    private static func goesOnInTheRow(_ line: Line, on page: Page) -> Bool {
        guard let next = page.neighbor(of: line, toTheRight: true) else { return false }
        let sameSize = max(line.frame.height, next.frame.height) < min(line.frame.height, next.frame.height) * 1.3
        return sameSize && next.frame.minX - line.frame.maxX < line.frame.height * 2.5 && startsWithConnector(next)
    }

    /// Followed by a legal form on the page: "Page & Fils SARL".
    private static func isCompanyName(_ line: Line, evidence: IssuerEvidence) -> Bool {
        let name = letters(issuerName(of: line))
        return evidence.legalNames.contains { letters($0.name) == name }
    }

    /// "Your account summary", "Pour nous contacter", but not "Clinique Notre Dame".
    private static func addressesTheReader(_ line: Line) -> Bool {
        let words = line.words.map(\.key)
        return words.indices.contains { index in
            DocumentVocabulary.pronouns.contains(words[index]) && !(index + 1 < words.count && ["dame", "lady"].contains(words[index + 1]))
        }
    }

    /// "Mme Camille Arnaud", "À l'attention de Camille Arnaud".
    private static func startsLikeRecipient(_ line: Line) -> Bool {
        let words = line.words.map(\.undottedKey)
        guard let first = words.first else { return false }
        return DocumentVocabulary.recipientPrefixes.contains(first)
            || (2...3).contains { count in words.count >= count && DocumentVocabulary.recipientPrefixes.contains(words.prefix(count).joined(separator: " ")) }
    }

    /// "Bonjour Camille,", "Merci et à bientôt": a greeting or thanks, but not the name of a shop starting with such a word, as "CIAO LUMEN" set in large letters over a receipt.
    /// In large letters, it still is one when it goes on as a sentence, ends with a comma or comes after the amounts of a receipt.
    private static func isGreeting(_ line: Line, on page: Page) -> Bool {
        let words = line.words.map(\.undottedKey)
        guard let first = words.first, DocumentVocabulary.greetings.contains(first) else { return false }
        let next = words.dropFirst().first.map { String($0.split(separator: "'").first ?? "") }
        let isSentence = next.map(DocumentVocabulary.greetingLinks.contains) ?? true
        let closesTheAmounts = page.lines.contains { $0.role == .amountRow && $0.frame.maxY <= line.frame.minY }
        return !page.isLarge(line) || line.text.hasSuffix(",") || isSentence || closesTheAmounts
    }

    /// The lines labeling an amount, as the rows of a receipt or a table: "TOTAL", "Card", "Pain aux noix"; never the issuer.
    /// Only the nearest words on the left of an amount label it, past columns of numbers such as quantities: a name in another column does not.
    private static func amountLabels(of page: Page) -> Set<Int> {
        var labels = Set<Int>()
        for amount in page.lines where isAmount(amount.text) {
            let label = page.lines.indices.filter { index in
                let line = page.lines[index]
                return line.text.contains(where: \.isLetter) && !isQuantity(line.text) && amount.frame.minX >= line.frame.maxX - 0.01
                    && abs(amount.frame.midY - line.frame.midY) < max(amount.frame.height, line.frame.height) / 2
            }.max { page.lines[$0].frame.maxX < page.lines[$1].frame.maxX }
            if let label { labels.insert(label) }
        }
        return labels
    }

    private static func isQuantity(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /\d+(?:[.,]\d+)?(?:\s*[x×*]\s*\d+(?:[.,]\d+)?)?(?:\s+\p{L}+)?/) != nil
    }

    private static func isAmount(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[-−]?(?:[€$£]\s?)?\d{1,3}(?:[ .,'\u{00A0}\u{202F}]?\d{3})*[.,]\d{2}(?:\s?(?:€|EUR|\$|£|CHF))?/) != nil
    }

    /// The lines naming whom the document is for or who handles it: stacked under "Herrn und Frau" or "Bill to", or next to "Suivi par :".
    /// A lone letter such as "M" or "E" is not enough, as it is more often the symbol of a logo over its name.
    private static func recipientLines(of page: Page) -> Set<Int> {
        var recipients = Set<Int>()
        for (index, line) in page.lines.enumerated() {
            let words = line.words.map(\.undottedKey)
            let isPrefix = (1...3).contains(words.count) && words.allSatisfy { DocumentVocabulary.recipientPrefixes.contains($0) || linkingWords.contains($0) }
                && words.contains { $0.count > 1 && DocumentVocabulary.recipientPrefixes.contains($0) }
            let isLabel = DocumentVocabulary.recipientLabels.contains(words.joined(separator: " "))
            guard isPrefix || isLabel else { continue }
            var stacked = [line]
            for next in page.lines.indices where next > index && stacked.count <= 2 && isRightUnder(page.lines[next], stacked[stacked.count - 1]) && !isAddress(page.lines[next]) {
                recipients.insert(next)
                stacked.append(page.lines[next])
            }
            if isLabel, let value = page.neighbor(of: line, toTheRight: true), let valueIndex = page.lines.firstIndex(where: { $0.frame == value.frame }) {
                recipients.insert(valueIndex)
            }
        }
        return recipients
    }

    /// The lines stacked right under a name such as "Docteur Camille Arnaud": the specialty and titles of that person, not other issuers.
    private static func credentialLines(of page: Page) -> Set<Int> {
        var credentials = Set<Int>()
        for (index, line) in page.lines.enumerated() where line.startsWithProfessionalTitle {
            var last = line
            for next in page.lines.indices where next > index && isRightUnder(page.lines[next], last) && page.lines[next].frame.minX > last.frame.minX - 0.02 {
                if page.lines[next].startsWithProfessionalTitle { break }
                credentials.insert(next)
                last = page.lines[next]
            }
        }
        return credentials
    }

    /// Each line with the lines right under it that start with "de" or "d'", as a name or a sentence wrapped on several lines,
    /// or that are as large as a short large line, as a name set on two lines in a logo; with the indices of the lines it joins.
    private static func joiningContinuations(of page: Page) -> [(indices: [Int], line: Line)] {
        var result: [(indices: [Int], line: Line)] = []
        var continuations = Set<Int>()
        for (index, line) in page.lines.enumerated() where !continuations.contains(index) {
            var indices = [index]
            while let last = indices.last, let next = page.lines.indices.first(where: { $0 > last && !continuations.contains($0) && continues(page.lines[$0], after: page.lines[last], on: page) }) {
                indices.append(next)
                continuations.insert(next)
            }
            result.append((indices, indices.count == 1 ? line : joined(indices.map { page.lines[$0] })))
        }
        return result
    }

    private static func continues(_ line: Line, after previous: Line, on page: Page) -> Bool {
        guard isRightUnder(line, previous) else { return false }
        if startsWithConnector(line) || endsWithSmallWord(previous) || (isCapitals(previous) && isCapitals(line) && startsWithConnector(line, inCapitals: true)) { return true }
        let isShort = previous.words.count <= 2 && line.words.count <= 2
        if isShort && previous.text.hasSuffix("-") && previous.text.dropLast().last?.isLetter == true && line.text.first?.isLetter == true { return true }
        let sameSize = max(line.frame.height, previous.frame.height) < min(line.frame.height, previous.frame.height) * 1.3
        return (page.isLarge(line) || page.isLarge(previous)) && sameSize && isShort && line.text.first?.isUppercase == true
    }

    /// Right under the line above, starting at its left edge or within it, or centered on it as in a logo.
    static func isRightUnder(_ line: Line, _ previous: Line) -> Bool {
        let gap = line.frame.minY - previous.frame.maxY
        let isAligned = (line.frame.minX > previous.frame.minX - 0.02 && line.frame.minX < previous.frame.maxX) || abs(line.frame.midX - previous.frame.midX) < 0.03
        return isAligned && gap > -min(line.frame.height, previous.frame.height) * 0.5 && gap < min(line.frame.height, previous.frame.height)
    }

    /// Whether a name read uncertainly is right: confirmed by a web domain or a legal name, printed again, naming a taxi, or set over the street of the shop on a receipt.
    /// Over a street on another document, it is more often the reader.
    private static func isCredible(_ line: Line, on page: Page, kind: Kind, evidence: IssuerEvidence) -> Bool {
        isConfirmed(line, by: evidence) || namesATaxi(line) || isPrintedAgain(line, on: page, isReceipt: kind.documentType == .receipt) || (kind.documentType == .receipt && isOverAStreet(line, on: page))
    }

    /// Whether the name is read the same elsewhere on the page, as "MOLVERE" in "Molvere vous remercie". It is more often a street or a city in an address, a label on the same row,
    /// a piece of a phrase next to a slash, a common word when always in lowercase, and the reader in the address window of a letter.
    private static func isPrintedAgain(_ line: Line, on page: Page, isReceipt: Bool) -> Bool {
        let isInAddressWindow = !isReceipt && line.frame.minX >= 0.4 && line.frame.minY >= 0.12 && !page.isLarge(line)
        if isInAddressWindow || line.text.contains("/") { return false }
        let isCapitalized = line.text.contains(where: \.isUppercase)
        let name = OwnerMatcher.words(issuerName(of: line))
        guard let first = name.first, !smallWords.subtracting(articles).contains(first), name.joined().filter(\.isLetter).count >= 4 else { return false }
        return page.lines.contains { other in
            other.isOnTheIssuerSide && abs(other.frame.midY - line.frame.midY) > max(other.frame.height, line.frame.height) / 2
                && (isCapitalized || other.text.contains(where: \.isUppercase)) && !other.text.contains("@") && !isAddress(other)
                && PaperlessMatcher.contains(OwnerMatcher.words(other.text), name)
        }
    }

    /// Whether a web domain confirms the name, or a legal name is the name: every longer word of the domain is in the name, as "verdalis.fr" for "VeRDaLiS",
    /// or a word of six letters or more of the name is in the domain, as "cabinet-delabruyere.fr" for "LA BRUYÈRE"; a shorter word such as a city is not enough,
    /// nor a piece of a logo starting with "de".
    private static func isConfirmed(_ line: Line, by evidence: IssuerEvidence) -> Bool {
        let issuerName = issuerName(of: line)
        let name = letters(issuerName)
        let words = issuerName.split(whereSeparator: \.isWhitespace).map { letters(String($0)) }
        let isPiece = words.first.map { smallWords.subtracting(articles).contains($0) } ?? true
        let longWords = isPiece ? [] : words.filter { $0.count >= 6 }
        return evidence.domains.contains { domain in
            let stem = domain.domain.split(separator: ".").first ?? ""
            let words = stem.split(separator: "-").filter { $0.count >= 4 }
            let stemLetters = stem.filter(\.isLetter)
            return (!words.isEmpty && words.allSatisfy { name.contains($0.filter(\.isLetter)) }) || longWords.contains { stemLetters.contains($0) }
        } || evidence.legalNames.contains { letters($0.name) == name }
    }

    /// "VORELLE TAXIS": a name with the word of its trade, as a taxi prints at the top of its meter receipt, read right even when uncertainly.
    private static func namesATaxi(_ line: Line) -> Bool {
        let words = line.words.map(\.undottedKey)
        return words.contains(where: DocumentVocabulary.taxiWords.contains) && words.contains { !DocumentVocabulary.taxiWords.contains($0) && $0.filter(\.isLetter).count >= 3 }
    }

    /// Articles start names as well as they end lines: "l'Assurance Maladie", "la Poste".
    private static let articles: Set<String> = ["la", "le", "les", "the", "il", "l"]

    /// Whether the line ends with a lowercase "de", "of" or "la", so it goes on with the line under it, as in "Louis de" over "LA BRUYÈRE".
    private static func endsWithSmallWord(_ line: Line) -> Bool {
        guard let last = line.tokens.last, last.text.first?.isLowercase == true else { return false }
        return smallWords.contains(String(last.text))
    }

    /// Whether the line starts with a lowercase "de" or "d'", so it ends a line above it instead of starting a name;
    /// `inCapitals` also takes "DE" or "D'", as in a name written in capitals.
    private static func startsWithConnector(_ line: Line, inCapitals: Bool = false) -> Bool {
        guard let first = line.tokens.first, first.text.first?.isLowercase == true || inCapitals else { return false }
        let word = inCapitals ? first.text.lowercased() : String(first.text)
        return smallWords.subtracting(articles).contains(word)
            || elisions.subtracting(articles).contains { word.hasPrefix($0 + "'") || word.hasPrefix($0 + "’") }
    }

    private static func isCapitals(_ line: Line) -> Bool {
        let letters = line.text.filter(\.isLetter)
        return letters.count >= 2 && letters.allSatisfy(\.isUppercase)
    }

    /// The most prominent candidate, strengthened by legal forms, domains and company identifiers, and by organization names when that is not enough.
    static func issuer(among candidates: [Line], page: Page, evidence: IssuerEvidence) -> String? {
        var scored = candidates.map { line -> (line: Line, score: Double, isLikely: Bool) in
            let prominence = 2 * min(line.frame.height / page.bodyHeight, 3) + (0.3 - line.frame.minY) * 5
            let name = issuerName(of: line)
            let letters = Self.letters(name)
            let below = page.lines.filter { $0.frame.minY > line.frame.minY && $0.frame.minY - line.frame.maxY < line.frame.height * 2.5 }
            let bonuses: [Double] = [
                line.words.contains(where: isLegalForm) ? 3 : 0,
                evidence.domains.contains { domain($0.domain, matches: name) } ? 3 : 0,
                evidence.legalNames.contains { $0.line != line.text && (Self.letters($0.name) == letters || nameWords(of: $0.name).starts(with: nameWords(of: name))) } ? 4 : 0,
                line.startsWithProfessionalTitle ? 2 : 0,
                below.prefix(2).contains { !IssuerEvidence.identifiers(in: $0.text).isEmpty || $0.words.first.map(isLegalForm) == true } ? 2 : 0,
                isUnderIssuerLabel(line, on: page) ? 4 : 0,
            ]
            return (line, prominence + bonuses.reduce(0, +), bonuses.contains { $0 > 0 } || page.isLarge(line))
        }
        scored = absorbingFragments(scored, page: page)
        let ranked = scored.map(\.score).sorted(by: >)
        if ranked.count >= 2, ranked[0] - ranked[1] < 1 {
            let organizations = Self.organizations(in: page)
            for index in scored.indices {
                let letters = Self.letters(issuerName(of: scored[index].line))
                if organizations.contains(where: { $0.contains(letters) && letters.count * 3 >= $0.count * 2 }) { scored[index].score += 1 }
            }
        }
        let legalNames = evidence.legalNames.filter { name in
            !isGeneric(name.name) && (name.isInHeaderOrFooter || name.hasIdentifier || evidence.domains.contains { domain($0.domain, matches: name.name) })
        }
        let group = group(among: legalNames.map(\.name))
        let company = group ?? legalNames.first?.name
        guard let best = scored.max(by: { $0.score < $1.score }), best.isLikely || company == nil else { return company }
        let name = issuerName(of: best.line)
        if let group, let word = nameWords(of: name).first, let groupWord = nameWords(of: group).first, isMisreading(word, of: groupWord) { return group }
        return name
    }

    /// Whether a word is a longer word read with one letter wrong, missing or extra, as "HALVOR" or "Halvoraa" in a logo for "Halvora".
    private static func isMisreading(_ word: String, of other: String) -> Bool {
        let (a, b) = (Array(word), Array(other))
        guard a != b, min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        let prefix = zip(a, b).prefix { $0 == $1 }.count
        let suffix = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
        return prefix + suffix >= max(a.count, b.count) - 1
    }

    /// The name the companies of a group listed together share, as "Halvora" for "Halvora Iard" and "Halvora Vie": read alike twice, it is no misreading.
    private static func group(among names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let group = names.filter { nameWords(of: $0).first == nameWords(of: first).first }
        guard group.count >= 2 else { return nil }
        let shared = group.dropFirst().reduce(nameWords(of: first).count) { count, name in min(count, zip(nameWords(of: first), nameWords(of: name)).prefix { $0 == $1 }.count) }
        let name = first.split(whereSeparator: \.isWhitespace).prefix(shared).joined(separator: " ")
        return isGeneric(name) ? nil : name
    }

    /// The letters of each word of a name.
    private static func nameWords(of name: String) -> [String] {
        name.split(whereSeparator: \.isWhitespace).map { letters(String($0)) }
    }

    /// The pieces of a logo over the printed name, as "JUNIPER" and "BAKERY" over "Juniper Avenue Bakery": large candidates above a fuller one set right under the logo,
    /// holding together at least two of its words and no other, add their scores to it and leave. A single word over a longer line is more often a brand over a branch.
    private static func absorbingFragments(_ scored: [(line: Line, score: Double, isLikely: Bool)], page: Page) -> [(line: Line, score: Double, isLikely: Bool)] {
        var result = scored.sorted { $0.line.frame.minY < $1.line.frame.minY }
        let words = { (line: Line) in Set(line.words.map(\.key).filter { $0.contains(where: \.isLetter) }) }
        let isPiece = { (line: Line, name: Set<String>) in page.isLarge(line) && !words(line).isEmpty && words(line).isStrictSubset(of: name) }
        var index = 0
        while index < result.count {
            let line = result[index].line
            let name = words(line)
            let isUnderTheLogo = page.lines.contains { piece in
                let gap = line.frame.minY - piece.frame.maxY
                return isPiece(piece, name) && gap > -piece.frame.height * 0.5 && gap < piece.frame.height
            }
            let fragments = result.indices.filter { $0 < index && isPiece(result[$0].line, name) }
            if isUnderTheLogo, fragments.map({ words(result[$0].line) }).reduce(Set(), { $0.union($1) }).count >= 2 {
                result[index].score += fragments.map { result[$0].score }.reduce(0, +)
                result[index].isLikely = result[index].isLikely || fragments.contains { result[$0].isLikely }
                for fragment in fragments.reversed() { result.remove(at: fragment) }
                index -= fragments.count
            }
            index += 1
        }
        return result
    }

    private static let linkingWords: Set<String> = ["&", "a", "et", "und", "and", "e", "y"]

    /// Whether a name only tells what kind of sender it is or which country it is in, as "Assurances", "France" or "Avocats à la Cour", and not who:
    /// a country counts as a name after "de" or "of", as in "Banque de France", and such words set side by side without "et" or "à" make a name, as "Compagnie Générale".
    static func isGeneric(_ name: String) -> Bool {
        var previous = ""
        var generic = 0
        var isPhrase = false
        for word in name.split(whereSeparator: \.isWhitespace) {
            let key = folded(word)
            defer { previous = key }
            if word == "&" || smallWords.contains(key) || linkingWords.contains(key) {
                isPhrase = isPhrase || generic > 0
                continue
            }
            if key.isEmpty { continue }
            if DocumentVocabulary.genericNameWords.contains(key) || DocumentVocabulary.countries.contains(key) && !particles.contains(previous) && previous != "of" {
                generic += 1
                continue
            }
            return false
        }
        return generic <= 1 || isPhrase
    }

    /// Whether the line comes right after a label such as "Producer" or "Émis par", under it or on its right.
    private static func isUnderIssuerLabel(_ line: Line, on page: Page) -> Bool {
        page.lines.contains { label in
            guard DocumentVocabulary.issuerLabels.contains(label.words.map(\.undottedKey).joined(separator: " ")) else { return false }
            let gap = line.frame.minY - label.frame.maxY
            let isUnder = gap > -label.frame.height * 0.5 && gap < max(label.frame.height, line.frame.height) * 1.5 && abs(line.frame.minX - label.frame.minX) < 0.02
            return isUnder || page.neighbor(of: label, toTheRight: true)?.frame == line.frame
        }
    }

    /// The name on a line, without the legal form or what follows a separator, and at most five words not ending with "de" or "of".
    /// Lone letters around a logo read uncertainly are left out: they are usually its symbol or ornaments.
    static func issuerName(of line: Line) -> String {
        var words: [String] = []
        for token in line.tokens {
            if ["·", "|", "-", "–", "—", "("].contains(token.text) || token.text.hasPrefix("(") { break }
            let word = token.text.filter { !DocumentVocabulary.trademarkSigns.contains($0) }
            if !word.isEmpty { words.append(word) }
        }
        if line.confidence <= 0.5 {
            while words.count > 1, let first = words.first, first.filter(\.isLetter).count <= 1 { words.removeFirst() }
            while words.count > 1, let last = words.last, last.filter(\.isLetter).count <= 1 { words.removeLast() }
        }
        while let last = words.last, isLegalForm(Token(Substring(last))) || last.allSatisfy({ $0.isPunctuation }) {
            words.removeLast()
        }
        if let last = words.last, last.hasSuffix(",") { words[words.count - 1] = String(last.dropLast()) }
        if let last = words.last, last.hasSuffix("."), !last.dropLast().contains("."), last.filter(\.isLetter).count > 3 { words[words.count - 1] = String(last.dropLast()) }
        if line.confidence <= 0.5 { words = words.map(regularCapitals) }
        words = Array(words.prefix(5))
        while words.count > 1, let last = words.last, last.count > 1, smallWords.contains(last.lowercased()) { words.removeLast() }
        return titleCased(personCased(words)).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces).subtracting(CharacterSet(charactersIn: ".")))
    }

    private static let particles: Set<String> = ["de", "du", "des", "von", "van", "di", "del", "della", "da"]

    /// Calms down the surname of a person written in capitals: "Dr Pauline MARCHAL" becomes "Dr Pauline Marchal", "Louis de LA BRUYÈRE" becomes "Louis de La Bruyère".
    /// Only after a title such as Dr or Maître, or after the particle of a short name, so that acronyms of companies stay.
    private static func personCased(_ words: [String]) -> [String] {
        let isCapitals = { (word: String) in word.filter(\.isLetter).count >= 2 && word.filter(\.isLetter).allSatisfy(\.isUppercase) }
        let recased = { (word: String) in word.lowercased().split(separator: "-", omittingEmptySubsequences: false).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-") }
        guard let first = words.first else { return words }
        if isProfessionalTitle(Token(Substring(first))), !isCapitals(first) {
            return [first] + words.dropFirst().map { isCapitals($0) ? recased($0) : $0 }
        }
        guard words.count <= 4, first.first?.isUppercase == true, first.dropFirst().contains(where: \.isLowercase),
              let particle = words.indices.dropFirst().first(where: { particles.contains(words[$0]) }),
              particle + 1 < words.count, words[(particle + 1)...].allSatisfy(isCapitals) else { return words }
        return Array(words[...particle]) + words[(particle + 1)...].map(recased)
    }

    /// "VeRDaLiS" becomes "Verdalis": the letters of a logo are often read in the wrong case; acronyms and words in one case are kept.
    private static func regularCapitals(_ word: String) -> String {
        guard zip(word, word.dropFirst()).contains(where: { $0.isLowercase && $1.isUppercase }) else { return word }
        let lower = word.lowercased()
        return lower.prefix(1).uppercased() + lower.dropFirst()
    }

    static func isProfessionalTitle(_ token: Token) -> Bool {
        DocumentVocabulary.professionalTitles.contains(token.undottedKey)
    }

    static func isLegalForm(_ token: Token) -> Bool {
        DocumentVocabulary.legalForms.contains(token.undottedKey) && token.text.contains(where: \.isUppercase) && token.text.count <= 7
    }

    /// Letters only, folded, for comparing names with domains: "Lindgrün" gives "lindgrun".
    static func letters(_ text: String) -> String {
        folded(text).filter(\.isLetter)
    }

    /// Whether a domain is made of the name, or of one of its longer words: "maler-kessler.de" for "Malerbetrieb Kessler", "lindgruen.de" for "Lindgrün".
    static func domain(_ domain: String, matches name: String) -> Bool {
        let spellings = Set([letters(name), letters(name.lowercased().replacing("ä", with: "ae").replacing("ö", with: "oe").replacing("ü", with: "ue").replacing("ß", with: "ss"))])
        guard let shortest = spellings.map(\.count).min(), shortest >= 3 else { return false }
        let stem = domain.split(separator: ".").first.map(String.init) ?? domain
        let parts = [stem.filter(\.isLetter)] + stem.split(separator: "-").map(String.init).filter { $0.count >= 5 }
        return parts.contains { part in
            part.count >= 4 && spellings.contains { $0.contains(part) || ($0.count >= 5 && part.contains($0)) }
        }
    }

    // MARK: Date

    /// What tells a date is the date of the document, weakest first; the first of equally told dates wins.
    enum DateEvidence: Int, Comparable {
        /// The date of a debit notice only when nothing else is dated.
        case debit
        case body
        case periodEnd
        /// "Suite à votre demande du", "Betreff: Ihre Anfrage vom": the date of the reader's letter, not of this one.
        case reference
        case header
        case dateWord
        case dateLabel
        case issueLabel

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct FoundDate {
        var date: Date
        var evidence: DateEvidence
    }

    /// A date more than a week after `scanned` dates the page only when nothing else does: a page is printed before it is scanned,
    /// but an invoice may be dated a few days ahead and a ticket only by its coming event.
    func date(in page: Page, scanned: Date? = nil) -> Date? {
        let monthFirst = Self.isMonthFirst(page, scanned: scanned, timeZone: timeZone) ?? monthFirst
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let latest = scanned.flatMap { calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: $0)) }
        func rank(_ found: FoundDate) -> (Int, DateEvidence) {
            (latest.map { found.date < $0 ? 1 : 0 } ?? 1, found.evidence)
        }
        var best: FoundDate?
        for line in page.lines where !line.isOwn {
            for found in dates(on: line, page: page, monthFirst: monthFirst) where best.map({ rank(found) > rank($0) }) ?? true {
                best = found
            }
        }
        return best?.date
    }

    /// A date with another one right under it is a row of a table of dates, as the operations of a statement, not the date of the document.
    private func isDateColumn(under line: Line, page: Page, monthFirst: Bool) -> Bool {
        page.lines.contains { other in
            page.line(over: other)?.frame == line.frame && !Self.dateMatches(in: other.folded, monthFirst: monthFirst, timeZone: timeZone).isEmpty
        }
    }

    private func dates(on line: Line, page: Page, monthFirst: Bool) -> [FoundDate] {
        let text = line.folded
        let matches = Self.dateMatches(in: text, monthFirst: monthFirst, timeZone: timeZone)
        return matches.enumerated().compactMap { index, match in
            let previousEnd = index > 0 ? matches[index - 1].range.upperBound : text.startIndex
            if Self.lawReference.firstMatch(in: text, range: NSRange(previousEnd..<match.range.lowerBound, in: text)) != nil { return nil }
            let between = Self.trimmed(text[previousEnd..<match.range.lowerBound])
            let isPeriodEnd = index > 0 && DocumentVocabulary.periodEnds.contains(between)
            let next = index + 1 < matches.count ? Self.trimmed(text[match.range.upperBound..<matches[index + 1].range.lowerBound]) : nil
            if let next, DocumentVocabulary.periodEnds.contains(next) { return nil }

            let prefix = text[text.startIndex..<(isPeriodEnd ? matches[0].range.lowerBound : match.range.lowerBound)]
            let field = Self.trimmed(prefix.split(omittingEmptySubsequences: false, whereSeparator: { "·|".contains($0) }).last ?? "")
            var label = Self.starts(with: Self.dateFieldLabels, field) ? field : Self.trimmed(prefix)
            if label.isEmpty, let header = page.line(over: line).map({ Self.trimmed(Substring($0.folded)) }), DocumentVocabulary.dateNouns.contains(header), !isDateColumn(under: line, page: page, monthFirst: monthFirst) {
                label = header
            } else if label.isEmpty, let neighbor = page.neighbor(of: line, toTheRight: false) {
                label = Self.trimmed(Substring(neighbor.folded))
            }
            if Self.contains(Self.otherDateLabels, in: label) { return nil }
            if Self.contains(Self.debitDateLabels, in: label), !Self.starts(with: Self.debitDateFields, label) { return nil }
            var words = label.split(separator: " ").map(String.init)
            let followsWeekday = words.last.map(DocumentVocabulary.weekdays.contains) == true
            if followsWeekday {
                words.removeLast()
                label = Self.trimmed(Substring(words.joined(separator: " ")))
            }
            let isInSentence = text.distance(from: text.startIndex, to: match.range.lowerBound) > 40
            let isIssueLabel = isInSentence ? Self.starts(with: Self.issueDateLabels, label) : Self.contains(Self.issueDateLabels, in: label)
            let evidence: DateEvidence
            if Self.contains(Self.debitDateLabels, in: label) {
                evidence = .debit
            } else if words.last.map(DocumentVocabulary.datePrepositions.contains) == true,
                      Self.contains(Self.readerWords, in: label), Self.contains(Self.correspondenceWords, in: label) {
                evidence = .reference
            } else if isIssueLabel {
                evidence = .issueLabel
            } else if label == "le" || DocumentVocabulary.dateNouns.contains(label) || Self.placeAndDate.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil {
                evidence = .dateLabel
            } else if isInSentence {
                evidence = .body
            } else if followsWeekday || words.last.map(DocumentVocabulary.dateLabels.contains) == true {
                evidence = .dateWord
            } else if isPeriodEnd {
                evidence = .periodEnd
            } else {
                evidence = line.frame.minY < 0.3 ? .header : .body
            }
            return FoundDate(date: match.date, evidence: evidence)
        }
    }

    /// Whether the page writes 03/04/2026 month first: told by its dates that can be read only one way, as 11/30/2026 or 25/11/2026,
    /// else by more clues of the United States than of a country writing the day first, else by the reading dated shortly before `scanned`;
    /// nil when the page tells nothing. English alone tells nothing: the United Kingdom, Ireland, Australia and India write the day first.
    static func isMonthFirst(_ page: Page, scanned: Date? = nil, timeZone: TimeZone = .current) -> Bool? {
        let text = page.lines.map(\.text).joined(separator: "\n")
        let whole = NSRange(text.startIndex..., in: text)
        var proofs = 0
        var ambiguous: [(a: Int, b: Int, year: Int)] = []
        for result in numericDate.matches(in: text, range: whole) {
            let groups = (1..<result.numberOfRanges).map { Range(result.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
            guard groups[1] != ".", groups[1] != "-" || groups[3].count == 4, let a = Int(groups[0]), let b = Int(groups[2]), let year = Int(groups[3]), a > 0, b > 0 else { continue }
            if (13...31).contains(a), b <= 12 { proofs -= 1 } else if (13...31).contains(b), a <= 12 { proofs += 1 }
            if a <= 12, b <= 12, a != b { ambiguous.append((a, b, groups[3].count == 2 ? year + 2000 : year)) }
        }
        if proofs != 0 { return proofs > 0 }
        let hasUSAddress = usAddress.matches(in: text, range: whole).contains { result in
            Range(result.range(at: 1), in: text).map { DocumentVocabulary.usStates.contains(String(text[$0])) } == true
        }
        let usClues = [hasUSAddress, usPhone.firstMatch(in: text, range: whole) != nil].count { $0 }
        let dayFirstClues = [postcode.firstMatch(in: text, range: whole) != nil, text.contains("€"), isInDayFirstLanguage(text)].count { $0 }
        if usClues != dayFirstClues { return usClues > dayFirstClues }
        return scanned.flatMap { isMonthFirst(readings: ambiguous, scanned: $0, timeZone: timeZone) }
    }

    /// A receipt or a letter is scanned within weeks of its date: scanned on December 2, 12/01/2026 is December 1, as January 12 is months before.
    private static func isMonthFirst(readings: [(a: Int, b: Int, year: Int)], scanned: Date, timeZone: TimeZone) -> Bool? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let scanDay = calendar.startOfDay(for: scanned)
        func isRecent(_ year: Int, _ month: Int, _ day: Int) -> Bool {
            guard let date = Self.date(year, month, day, in: calendar), let days = calendar.dateComponents([.day], from: scanDay, to: calendar.startOfDay(for: date)).day else { return false }
            return (-31...1).contains(days)
        }
        let votes = readings.reduce(0) { votes, reading in
            let (monthFirst, dayFirst) = (isRecent(reading.year, reading.a, reading.b), isRecent(reading.year, reading.b, reading.a))
            return votes + (monthFirst == dayFirst ? 0 : monthFirst ? 1 : -1)
        }
        return votes == 0 ? nil : votes > 0
    }

    private static let usAddress = try! NSRegularExpression(pattern: #"\b([A-Z]{2})\.?,? +[0-9]{5}(?:-[0-9]{4})?(?![\d\-])"#)
    private static let usPhone = try! NSRegularExpression(pattern: #"(?<![\d\-])(?:\([0-9]{3}\) ?|[0-9]{3}-)[0-9]{3}-[0-9]{4}(?![\d\-])"#)
    private static let dayFirstLanguages: Set<NLLanguage> = [
        .french, .german, .spanish, .italian, .catalan, .portuguese, .dutch, .danish, .swedish, .norwegian, .finnish, .polish, .czech, .slovak,
        .romanian, .croatian, .greek, .turkish, .russian, .ukrainian,
    ]

    private static func isInDayFirstLanguage(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage.map(dayFirstLanguages.contains) == true
    }

    /// "Lyon, le", "Leipzig, den", "En Madrid, a", "Bologna,"; a plain "Le" or "Date" before the date counts as much.
    private static let placeAndDate = try! NSRegularExpression(pattern: #"^(fait a |en )?[\p{L}' \-]{2,30}, ?(le|den|a|li|il)?$"#)
    private static let lawReference = try! NSRegularExpression(pattern: #"\b(?:"# + DocumentVocabulary.lawDatePrepositions.map { law, prepositions in
        NSRegularExpression.escapedPattern(for: folded(law)) + #"\b[^;:]{0,40}?\b(?:"# + prepositions.joined(separator: "|") + ")"
    }.joined(separator: "|") + #")\s*$"#)
    private static let postcode = try! NSRegularExpression(pattern: #"\b[A-Z]{1,2}\d[A-Z\d]? ?\d[A-Z]{2}\b"#)

    private static func trimmed(_ text: Substring) -> String {
        text.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters).subtracting(CharacterSet(charactersIn: "-–")))
            .trimmingCharacters(in: .whitespaces)
    }

    private static func words(_ text: String) -> String {
        " " + text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"()".contains($0) }).joined(separator: " ") + " "
    }

    private static let issueDateLabels = DocumentVocabulary.issueDateLabels.map(words)
    private static let otherDateLabels = DocumentVocabulary.otherDateLabels.map(words)
    private static let debitDateLabels = DocumentVocabulary.debitDateLabels.map(words)
    /// "Date de prélèvement", "Abgebucht am": a label naming the debit date, unlike a sentence about the debit, as "Wir buchen den Betrag am".
    private static let debitDateFields = (DocumentVocabulary.debitDateLabels + DocumentVocabulary.dateNouns).map(words)
    private static let readerWords = DocumentVocabulary.readerWords.map(words)
    private static let correspondenceWords = DocumentVocabulary.correspondenceWords.map(words)
    private static let dateFieldLabels = (DocumentVocabulary.issueDateLabels + DocumentVocabulary.dateNouns).map(words)

    /// Whether one of the phrases, prepared with `words`, appears as whole words in the text.
    static func contains(_ phrases: [String], in text: String) -> Bool {
        let text = words(text)
        return phrases.contains { text.contains($0) }
    }

    /// Whether the text starts with one of the phrases, prepared with `words`: a long line starting so is a field label, not prose.
    private static func starts(with phrases: [String], _ text: String) -> Bool {
        let text = words(text)
        return phrases.contains { text.hasPrefix($0) }
    }

    struct DateMatch {
        var range: Range<String.Index>
        var date: Date
    }

    // Captures are [0-9], not \d: \d also matches digits such as ２ or ٢ that Int() cannot parse.
    private static let isoDate = try! NSRegularExpression(pattern: #"(?<!\d)([0-9]{4})[\-/.]([0-9]{1,2})[\-/.]([0-9]{1,2})(?!\d|[\-/.]\d)"#)
    private static let numericDate = try! NSRegularExpression(pattern: #"(?<![\d.,])([0-9]{1,2})([/.\-])([0-9]{1,2})[/.\-]([0-9]{4}|[0-9]{2})(?!\d|[.,]\d)"#)
    private static let dayMonthDate = try! NSRegularExpression(pattern: #"(?<!\d)([0-9]{1,2})(?:er|st|nd|rd|th|º|°)?\.?(?:\s+|-\s*|\s+-(?!\s))(?:de\s+)?(\p{L}+)\.?,?(?:\s+|\s*-\s*)(?:de\s+|del\s+)?([0-9]{4})(?!\d)"#)
    private static let monthDayDate = try! NSRegularExpression(pattern: #"\b(\p{L}+)\.?\s+([0-9]{1,2})(?:st|nd|rd|th)?,?\s+([0-9]{4})(?!\d)"#)

    /// Every date written on the folded text, in order: 2026-03-14, 14/03/2026, 14.03.26 (always day first), 14 mars 2026, 14-MAR-2026, March 14, 2026, 14 de marzo de 2026.
    static func dateMatches(in text: String, monthFirst: Bool, timeZone: TimeZone) -> [DateMatch] {
        guard text.count(where: \.isNumber) >= 4 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var found: [DateMatch] = []
        let whole = NSRange(text.startIndex..., in: text)
        func each(_ expression: NSRegularExpression, _ body: ([String]) -> Date?) {
            for result in expression.matches(in: text, range: whole) {
                guard let range = Range(result.range, in: text), !found.contains(where: { $0.range.overlaps(range) }) else { continue }
                let groups = (1..<result.numberOfRanges).map { Range(result.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
                if let date = body(groups) { found.append(DateMatch(range: range, date: date)) }
            }
        }
        each(isoDate) { groups in date(Int(groups[0])!, Int(groups[1])!, Int(groups[2])!, in: calendar) }
        each(numericDate) { groups in
            let (a, b) = (Int(groups[0])!, Int(groups[2])!)
            var year = Int(groups[3])!
            if groups[3].count == 2 {
                guard groups[1] != "-" else { return nil }
                year += 2000
            }
            let (day, month) = groups[1] == "." || a > 12 ? (a, b) : b > 12 || monthFirst ? (b, a) : (a, b)
            return date(year, month, day, in: calendar)
        }
        each(dayMonthDate) { groups in DocumentVocabulary.months[groups[1]].flatMap { date(Int(groups[2])!, $0, Int(groups[0])!, in: calendar) } }
        each(monthDayDate) { groups in DocumentVocabulary.months[groups[0]].flatMap { date(Int(groups[2])!, $0, Int(groups[1])!, in: calendar) } }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Noon, so the day stays the same when read a few hours away from the time zone.
    private static func date(_ year: Int, _ month: Int, _ day: Int, in calendar: Calendar) -> Date? {
        guard (1990...2100).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }
}
