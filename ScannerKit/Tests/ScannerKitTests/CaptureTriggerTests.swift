import CoreGraphics
import ScannerKit
import Testing

struct CaptureTriggerTests {
    let page = Quad.rect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)

    @Test func capturesAPageHeldStill() {
        var trigger = CaptureTrigger()
        #expect(trigger.update(quad: page, at: 0) == .steadying(progress: 0))
        #expect(trigger.update(quad: page.offset(by: 0.005), at: 0.25) == .steadying(progress: 0.5))
        #expect(trigger.update(quad: page, at: 0.5) == .capture(page))
    }

    @Test func movingRestartsTheCountdown() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        _ = trigger.update(quad: page, at: 0.4)
        let moved = page.offset(by: 0.05)
        #expect(trigger.update(quad: moved, at: 0.45) == .steadying(progress: 0))
        #expect(trigger.update(quad: moved, at: 0.8) != .capture(moved))
        #expect(trigger.update(quad: moved, at: 1.0) == .capture(moved))
    }

    @Test func slowDriftCountsAsMovement() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        _ = trigger.update(quad: page.offset(by: 0.01), at: 0.2)
        #expect(trigger.update(quad: page.offset(by: 0.02), at: 0.4) == .steadying(progress: 0))
    }

    @Test func ignoresSmallPages() {
        var trigger = CaptureTrigger()
        let small = Quad.rect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        #expect(trigger.update(quad: small, at: 0) == .pageTooSmall)
        #expect(trigger.update(quad: small, at: 1) == .pageTooSmall)
        #expect(trigger.update(quad: nil, at: 2) == .searching)
    }

    @Test func neverCapturesAPageThatGoesBeyondTheImage() {
        var trigger = CaptureTrigger()
        let cutOff = Quad(topLeft: CGPoint(x: 0.25, y: 0.004), topRight: CGPoint(x: 1, y: 0.004), bottomRight: CGPoint(x: 1, y: 0.996), bottomLeft: CGPoint(x: 0.007, y: 0.996))
        #expect(trigger.update(quad: cutOff, at: 0) == .pageCutOff)
        #expect(trigger.update(quad: cutOff, at: 1) == .pageCutOff)
        #expect(trigger.update(quad: cutOff, at: 2) == .pageCutOff)
    }

    @Test func countdownStartsOnceTheWholePageIsVisible() {
        var trigger = CaptureTrigger()
        let cutOff = Quad.rect(x: 0.1, y: 0.01, width: 0.8, height: 0.8)
        _ = trigger.update(quad: page, at: 0)
        #expect(trigger.update(quad: cutOff, at: 0.3) == .pageCutOff)
        #expect(trigger.update(quad: page, at: 0.4) == .steadying(progress: 0))
        #expect(trigger.update(quad: page, at: 0.9) == .capture(page))
    }

    @Test func toleratesShortDetectionDrops() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        #expect(trigger.update(quad: nil, at: 0.2) == .steadying(progress: 0.4))
        #expect(trigger.update(quad: page, at: 0.5) == .capture(page))
    }

    @Test func longDetectionDropsRestart() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        #expect(trigger.update(quad: nil, at: 0.3) == .searching)
        #expect(trigger.update(quad: page, at: 0.5) == .steadying(progress: 0))
    }

    @Test func doesNotCaptureTheSamePageTwice() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        #expect(trigger.update(quad: page, at: 0.5) == .capture(page))
        #expect(trigger.update(quad: page, at: 1) == .waitingForNextPage)
        #expect(trigger.update(quad: page, at: 5) == .waitingForNextPage)
    }

    @Test func rearmsWhenThePageDisappears() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        _ = trigger.update(quad: page, at: 0.5)
        #expect(trigger.update(quad: nil, at: 0.6) == .waitingForNextPage)
        #expect(trigger.update(quad: nil, at: 1.05) == .searching)
        #expect(trigger.update(quad: page, at: 1.1) == .steadying(progress: 0))
        #expect(trigger.update(quad: page, at: 1.6) == .capture(page))
    }

    @Test func aBriefOcclusionDoesNotRearm() {
        var trigger = CaptureTrigger()
        _ = trigger.update(quad: page, at: 0)
        _ = trigger.update(quad: page, at: 0.5)
        #expect(trigger.update(quad: nil, at: 0.6) == .waitingForNextPage)
        #expect(trigger.update(quad: page, at: 0.7) == .waitingForNextPage)
        #expect(trigger.update(quad: nil, at: 0.8) == .waitingForNextPage)
        #expect(trigger.update(quad: nil, at: 1.1) == .waitingForNextPage)
    }

    @Test func rearmsWhenThePageMovesAway() {
        var trigger = CaptureTrigger()
        let page = Quad.rect(x: 0.1, y: 0.1, width: 0.6, height: 0.8)
        _ = trigger.update(quad: page, at: 0)
        _ = trigger.update(quad: page, at: 0.5)
        let other = page.offset(by: 0.15)
        #expect(trigger.update(quad: other, at: 0.6) == .steadying(progress: 0))
    }

    @Test func rearmsWhenTheContentChanges() {
        var trigger = CaptureTrigger()
        let first = PageSignature.uniform(0.5, stripe: 0)
        let second = PageSignature.uniform(0.5, stripe: 8)
        _ = trigger.update(quad: page, signature: first, at: 0)
        _ = trigger.update(quad: page, signature: first, at: 0.5)
        #expect(trigger.update(quad: page, signature: first, at: 0.6) == .waitingForNextPage)
        #expect(trigger.update(quad: page, signature: second, at: 0.7) == .steadying(progress: 0))
        #expect(trigger.update(quad: page, signature: second, at: 1.25) == .capture(page))
    }

    @Test func neverCapturesOnItsOwnInManualMode() {
        var trigger = CaptureTrigger()
        trigger.isAutomatic = false
        _ = trigger.update(quad: page, at: 0)
        #expect(trigger.update(quad: page, at: 5) == .steadying(progress: 0))
        trigger.didCapture(quad: page, signature: nil)
        #expect(trigger.update(quad: page, at: 6) == .waitingForNextPage)
    }

    @Test func aManualCaptureWithoutAPageRearmsWhenAPageAppears() {
        var trigger = CaptureTrigger()
        trigger.didCapture(quad: nil, signature: nil)
        #expect(trigger.update(quad: page, at: 0) == .steadying(progress: 0))
    }

    private let written = PageSignature(luminance: (0..<PageSignature.width * PageSignature.height).map { Float($0 % 2) })
    private let other = PageSignature(luminance: (0..<PageSignature.width * PageSignature.height).map { Float(1 - $0 % 2) })

    @Test func takesThePageInViewAgainEvenWhenThePhoneMoved() {
        var trigger = CaptureTrigger()
        let page = Quad.rect(x: 0.1, y: 0.1, width: 0.6, height: 0.8), moved = page.offset(by: 0.15)
        trigger.didCapture(quad: page, signature: written)
        trigger.retake(isLastCaptured: true, quad: moved, signature: written)
        #expect(trigger.update(quad: moved, signature: written, at: 1) == .steadying(progress: 0))
        #expect(trigger.update(quad: moved, signature: written, at: 1.5) == .capture(moved))
    }

    @Test(arguments: [true, false])
    func neverTakesAnotherPageInViewForTheOneToTakeAgain(isLastCaptured: Bool) {
        var trigger = CaptureTrigger()
        trigger.didCapture(quad: page, signature: written)
        trigger.retake(isLastCaptured: isLastCaptured, quad: page, signature: other)
        #expect(trigger.update(quad: page, signature: other, at: 1) == .waitingForNextPage)
        #expect(trigger.update(quad: page, signature: other, at: 2) == .waitingForNextPage)
        _ = trigger.update(quad: page, signature: written, at: 2.1)
        #expect(trigger.update(quad: page, signature: written, at: 2.6) == .capture(page))
    }
}

extension PageSignature {
    /// A uniform page with a dark horizontal band starting at row `stripe`.
    static func uniform(_ level: Float, stripe: Int) -> PageSignature {
        var values = [Float](repeating: level, count: width * height)
        for row in stripe..<min(height, stripe + 4) {
            for column in 0..<width { values[row * width + column] = 0 }
        }
        return PageSignature(luminance: values)
    }
}
