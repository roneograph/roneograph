import Foundation

/// The issuers the user already deals with: the names typed or corrected on earlier scans and the correspondents of their Paperless servers.
/// Printed on a page as a name of its own, one tells the issuer better than the layout does; one only mentioned in a sentence or in bank details does not.
public struct KnownIssuers: Sendable {
    /// How strongly a page shows a name, weakest first.
    enum Evidence: Int, Comparable {
        /// Anywhere else, as in "Payable to Northwind by transfer", in bank details or in the address window of a letter.
        case mention
        /// At the start of a line, followed by a legal form, as in "Northwind Labs SAS au capital de 10 000 €".
        case legalName
        /// At the start of a short line of the header, as in "Northwind Paris 18".
        case startOfHeaderLine
        /// A line of its own in the header, legal forms aside.
        case headerLine

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private struct Name: Hashable {
        let name: String
        let words: [String]
    }

    /// By their letters with words joined, so "NorthwindLabs" and "Northwind Labs" are one name.
    private let names: [String: Name]
    /// The letters of the longest name, past which no run of words can spell one.
    private let longest: Int

    /// Names too short or too generic to be told apart from other words, as "QX" or "Group", are left out.
    public init(_ names: [String] = []) {
        var byLetters: [String: Name] = [:]
        for name in names {
            let words = PaperlessMatcher.words(name)
            guard PaperlessMatcher.isDistinctive(words), byLetters[words.joined()] == nil else { continue }
            byLetters[words.joined()] = Name(name: name.trimmingCharacters(in: .whitespacesAndNewlines), words: words)
        }
        self.names = byLetters
        longest = byLetters.keys.map(\.count).max() ?? 0
    }

    public var isEmpty: Bool { names.isEmpty }

    public func contains(_ name: String) -> Bool {
        names[PaperlessMatcher.words(name).joined()] != nil
    }

    /// The known name the page shows best, unless another one is shown as well; otherwise `detected`.
    func issuer(on page: DocumentDetector.Page, detected: String?) -> String? {
        guard !names.isEmpty else { return detected }
        var shown = Self.widest(evidence(on: page).filter { $0.value >= .legalName })
        let senders = shown.filter { !Self.isPostageMark($0.key, on: page, detected: detected) }
        if !senders.isEmpty || detected != nil { shown = senders }
        guard let best = shown.values.max() else { return detected }
        let top = shown.filter { $0.value == best }
        return top.count == 1 ? top.first?.key.name : detected
    }

    /// A postal operator prints its name on the letters of others, once: it only sends the page when its name is there again or when the layout takes it for the issuer.
    private static func isPostageMark(_ name: Name, on page: DocumentDetector.Page, detected: String?) -> Bool {
        let letters = name.words.joined()
        guard DocumentVocabulary.postalOperators.contains(letters), detected.map({ PaperlessMatcher.words($0).joined() }) != letters else { return false }
        return page.lines.count { $0.isOnTheIssuerSide && PaperlessMatcher.contains(OwnerMatcher.words($0.text), name.words) } < 2
    }

    /// The best evidence of each known name on the page.
    private func evidence(on page: DocumentDetector.Page) -> [Name: Evidence] {
        var found: [Name: Evidence] = [:]
        for line in page.lines where line.isOnTheIssuerSide {
            let words = OwnerMatcher.words(line.text)
            for start in words.indices {
                var letters = ""
                for end in start..<words.count {
                    letters += words[end]
                    if letters.count > longest { break }
                    guard let name = names[letters] else { continue }
                    let evidence = Self.evidence(of: start..<(end + 1), in: words, line: line, page: page)
                    found[name] = max(found[name] ?? evidence, evidence)
                }
            }
        }
        return found
    }

    private static func evidence(of range: Range<Int>, in words: [String], line: DocumentDetector.Line, page: DocumentDetector.Page) -> Evidence {
        let isInHeader = line.frame.minY < 0.3
        let isInAddressWindow = isInHeader && line.frame.minX >= 0.5 && line.frame.minY >= 0.12 && !page.isLarge(line)
        if isInAddressWindow { return .mention }
        let others = (words[..<range.lowerBound] + words[range.upperBound...]).filter { !PaperlessMatcher.legalForms.contains($0) }
        if others.isEmpty && isInHeader { return .headerLine }
        guard range.lowerBound == 0 else { return .mention }
        if isInHeader && words.count <= range.count + 3 && !line.text.contains(":") { return .startOfHeaderLine }
        return words[range.upperBound...].prefix(4).contains(where: PaperlessMatcher.legalForms.contains) ? .legalName : .mention
    }

    /// Without the names held by another one, as "Northwind" when "Northwind Labs" is there too.
    private static func widest(_ found: [Name: Evidence]) -> [Name: Evidence] {
        found.filter { name, _ in
            !found.keys.contains { $0.words != name.words && PaperlessMatcher.contains($0.words, name.words) }
        }
    }
}
