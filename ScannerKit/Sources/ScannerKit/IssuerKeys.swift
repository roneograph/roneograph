import Foundation

/// How the issuer read on a page is recognized on the next documents; kept as read, whatever the user corrects.
public struct IssuerKeys: Equatable, Sendable, Codable {
    /// Web or email domains and company identifiers on the page; only the domains made of the issuer's name when there are some.
    public var evidence: [String]
    public var issuer: String?
    /// The issuer the layout told, when a known issuer shown on the page took its place.
    public var layoutIssuer: String?
    public var isKnown: Bool

    public init(evidence: [String] = [], issuer: String? = nil, layoutIssuer: String? = nil, isKnown: Bool = false) {
        self.evidence = evidence
        self.issuer = issuer
        self.layoutIssuer = layoutIssuer
        self.isKnown = isKnown
    }

    /// On a page that also shows another issuer, only the domains made of its name are its own.
    public var own: [String] {
        guard let issuer else { return evidence }
        let evidence = layoutKey == nil ? evidence : evidence.filter { DocumentDetector.domain($0, matches: issuer) }
        return Self.unique(evidence + [DocumentDetector.nameKey(issuer)])
    }

    /// The other issuer the layout told; nil when it is the known one written another way, as "Northwind Labs" for "NorthwindLabs".
    public var layoutKey: String? {
        guard let layoutIssuer, !(issuer.map { PaperlessMatcher.isSameName(layoutIssuer, as: $0) } ?? false) else { return nil }
        let key = DocumentDetector.nameKey(layoutIssuer)
        return key == issuer.map(DocumentDetector.nameKey) ? nil : key
    }

    // Folded name keys and extracted domains or identifiers cannot start with this prefix.
    private static let contextPrefix = "@issuer:"

    public var contextKey: String? {
        guard isKnown, let issuer, let layoutKey else { return nil }
        return "\(Self.contextPrefix)\(PaperlessMatcher.words(issuer).joined())|\(layoutKey)"
    }

    public static func isContextKey(_ key: String) -> Bool {
        key.hasPrefix(contextPrefix)
    }

    public var all: [String] {
        Self.unique(evidence + [issuer, layoutIssuer].compactMap { $0.map(DocumentDetector.nameKey) })
    }

    public func isReplaced(by current: String?) -> Bool {
        guard isKnown, let issuer else { return false }
        return current.map { $0 != issuer && !PaperlessMatcher.isSameName($0, as: issuer) } ?? true
    }

    /// A choice between two issuers belongs to that pair, not to either name on its own.
    public func learned(for current: String?, correctingIssuer: Bool = false) -> [String] {
        if correctingIssuer, let contextKey { return [contextKey] }
        return isReplaced(by: current) ? [contextKey].compactMap { $0 } : own
    }

    private static func unique(_ keys: [String]) -> [String] {
        keys.reduce(into: []) { keys, key in
            if !keys.contains(key) { keys.append(key) }
        }
    }
}
