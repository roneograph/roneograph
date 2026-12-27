import Foundation
import Observation
import ScannerKit

/// Asked before sending scans with pages that need a look and that the user did not keep.
public struct SendQuestion {
    public let method: SendMethod
    let scans: [ScanModel]
    public let alerts: [PageAlert]
    fileprivate let send: @MainActor () async -> Void
}

/// The send started from a send bar: it waits for the PDFs of the scans, asks about the pages that need a look, then runs; only one waits or runs at a time.
@MainActor @Observable
public final class SendBarModel {
    /// The way to send waiting for the PDFs; nil once it runs, and when they were already made.
    public private(set) var waiting: SendMethod?
    /// Whether a send runs; no other starts meanwhile.
    public private(set) var isSending = false
    /// Set while the user is asked whether to send pages that need a look.
    public private(set) var question: SendQuestion?
    /// The latest tap; an earlier one still waiting for the PDFs never sends.
    @ObservationIgnored private var request: UUID?

    public init() {}

    /// Sends the scans with `send` once their PDFs are made, and the user answered about their pages that need a look, rebuilding one deleted or renamed in Files, and again after an edit made while waiting; nothing is sent when one cannot be made.
    /// Tapping the waiting way again cancels it, another way takes its place, and nothing starts while a send runs.
    public func tap(_ method: SendMethod, scans: [ScanModel], send: @escaping @MainActor () async -> Void) {
        guard !isSending, !scans.isEmpty else { return }
        question = nil
        if waiting == method { return cancel() }
        let request = UUID()
        self.request = request
        waiting = scans.allSatisfy(\.hasCurrentPDF) ? nil : method
        Task {
            var inputs: [ScanModel.PDFInputs]
            repeat {
                inputs = scans.map(\.pdfInputs)
                for scan in scans { await scan.preparePDF() }
            } while self.request == request && (scans.map(\.pdfInputs) != inputs || scans.contains(where: \.isBusy))
            guard self.request == request else { return }
            cancel()
            guard scans.allSatisfy(\.hasCurrentPDF) else { return }
            let alerts = scans.flatMap(\.scan.pageAlerts)
            guard alerts.isEmpty else {
                question = SendQuestion(method: method, scans: scans, alerts: alerts, send: send)
                return
            }
            await run(send)
        }
    }

    /// Keeps the pages asked about, then sends.
    public func sendAnyway(_ question: SendQuestion) {
        self.question = nil
        guard !isSending else { return }
        for alert in question.alerts { question.scans.first { $0.id == alert.scanID }?.keepPage(alert.id) }
        Task { await run(question.send) }
    }

    /// Sends nothing, to look at the pages asked about.
    public func dismissQuestion() {
        question = nil
    }

    private func run(_ send: @MainActor () async -> Void) async {
        isSending = true
        await send()
        isSending = false
    }

    /// Stops waiting; the PDFs are still made, as a cancelled build would have to start over.
    public func cancel() {
        request = nil
        waiting = nil
        question = nil
    }
}
