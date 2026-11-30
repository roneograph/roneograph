import Foundation

/// How the issuer read on a page is recognized on the next documents; kept as read, whatever the user corrects.
public struct IssuerKeys: Equatable, Sendable, Codable {
    /// Web or email domains and company identifiers on the page, the domains made of the issuer's name first.
    public var evidence: [String]
    /// The issuer read on the page.
    public var issuer: String?
    /// The issuer the layout told, when a known issuer shown on the page took its place.
    public var layoutIssuer: String?
    /// Whether the issuer read is one the user already has: the page then tells that issuer, never another one set over it.
    public var isKnown: Bool

    public init(evidence: [String] = [], issuer: String? = nil, layoutIssuer: String? = nil, isKnown: Bool = false) {
        self.evidence = evidence
        self.issuer = issuer
        self.layoutIssuer = layoutIssuer
        self.isKnown = isKnown
    }

    /// The evidence and the name of the issuer read, which find what was learned for it.
    public var own: [String] {
        Self.unique(evidence + [issuer.map(DocumentDetector.nameKey)].compactMap { $0 })
    }

    /// The name the layout told, which finds the issuer the user set on pages whose layout told the same while a known issuer was shown.
    public var layoutKey: String? {
        layoutIssuer.map(DocumentDetector.nameKey)
    }

    /// Every key read on the page.
    public var all: [String] {
        Self.unique(own + [layoutKey].compactMap { $0 })
    }

    /// The keys what the user corrects is learned for while the scan has this issuer.
    /// Another issuer than the known one read only takes the name the layout told and the domains made of its own name, as the rest of the page tells the known one.
    public func learned(for current: String?) -> [String] {
        guard isKnown, let issuer, current.map({ $0 != issuer && !PaperlessMatcher.isSameName($0, as: issuer) }) ?? true else { return own }
        let domains = current.map { current in
            evidence.filter { DocumentDetector.domain($0, matches: current) && !DocumentDetector.domain($0, matches: issuer) }
        } ?? []
        return Self.unique([layoutKey].compactMap { $0 } + domains)
    }

    private static func unique(_ keys: [String]) -> [String] {
        keys.reduce(into: []) { keys, key in
            if !keys.contains(key) { keys.append(key) }
        }
    }
}
