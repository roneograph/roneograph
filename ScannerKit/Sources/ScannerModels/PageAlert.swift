import Foundation
import ScannerKit

/// A page that needs a look, until it is taken again, deleted or kept.
public struct PageAlert: Identifiable, Equatable, Sendable {
    /// The page.
    public let id: UUID
    public let scanID: UUID
    /// Where the page is in its scan, from 1.
    public let number: Int
    public let problem: PageProblem
}

extension Scan {
    /// The pages that need a look, in order.
    public var pageAlerts: [PageAlert] {
        pages.enumerated().compactMap { index, page in
            page.problem.map { PageAlert(id: page.id, scanID: id, number: index + 1, problem: $0) }
        }
    }

    /// The pages Home warns of: the ones of a scan not sent nor on its way to Paperless.
    public var alertsOnHome: [PageAlert] {
        sent == nil && archiving == nil ? pageAlerts : []
    }
}
