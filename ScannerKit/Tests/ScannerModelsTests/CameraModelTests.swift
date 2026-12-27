import CoreGraphics
import Foundation
import ScannerKit
import ScannerKitTesting
@testable import ScannerModels
import Testing

final class FakeCamera: CameraDevice, @unchecked Sendable {
    var isAvailable = true
    var isAuthorized = true
    var grantsAccess = true
    var failsPhotos = false
    var photo = SyntheticPhoto.jpeg()
    var onFrame: (@Sendable (LiveFrame) -> Void)?
    var onSmudge: (@Sendable (Float) -> Void)?
    var onInterruption: (@Sendable (Bool) -> Void)?
    private(set) var isRunning = false
    private(set) var photos = 0

    struct PhotoError: Error {}

    func requestAccess() async -> Bool { grantsAccess }
    func start() { isRunning = true }
    func stop() { isRunning = false }

    func capturePhoto(flash: FlashMode) async throws -> Data {
        photos += 1
        if failsPhotos { throw PhotoError() }
        return photo
    }
}

@MainActor
@Suite(.serialized)
final class CameraModelTests {
    let page = Quad.rect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    let size = CGSize(width: 1200, height: 1600)
    let fixture: Fixture
    let device = FakeCamera()
    let camera: CameraModel
    let scan: ScanModel
    /// Kept until the test ends, as they delete their folder then.
    private var fixtures: [Fixture] = []

    init() async throws {
        fixture = try Fixture()
        camera = CameraModel(device: device, settings: fixture.settings)
        scan = fixture.scanModel()
        await camera.start(scan: scan)
    }

    @Test func capturesAPageHeldStill() async {
        #expect(camera.hint == .pointAtPage)
        holdStill(camera, from: 0)
        #expect(camera.captures == 1)
        await camera.waitUntilIdle()
        #expect(device.photos == 1)
        #expect(fixture.store.all().first?.pages.count == 1)
        #expect(camera.hint == .added(1))
    }

    @Test func onlyTheShutterCapturesInManualMode() async {
        fixture.settings.value.autoCapture = false
        holdStill(camera, from: 0)
        #expect(camera.hint == .tapToCapture)
        #expect(camera.progress == 0)
        #expect(camera.captures == 0)

        camera.shutter()
        await camera.waitUntilIdle()
        #expect(device.photos == 1)
        holdStill(camera, from: 2)
        #expect(device.photos == 1)
    }

    @Test func saysWhenThePhotoFailsAndTriesAgain() async {
        device.failsPhotos = true
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        #expect(camera.hint == .captureFailed)

        device.failsPhotos = false
        holdStill(camera, from: 1)
        await camera.waitUntilIdle()
        #expect(device.photos == 2)
        #expect(camera.hint == .added(1))
    }

    @Test func aPhotoThatCannotBeSavedIsNotAddedAndPausesCaptureUntilTheFailureIsDismissed() async throws {
        let folder = fixture.store.directory(of: scan.id)
        try FileManager.default.createDirectory(at: fixture.store.scansDirectory, withIntermediateDirectories: true)
        try Data().write(to: folder)
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        #expect(device.photos == 1)
        #expect(scan.failure != nil)
        #expect(camera.pageCount == 0)
        #expect(camera.hint == .captureFailed)
        #expect(!camera.canCapture)

        holdStill(camera, from: 1)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(device.photos == 1)

        try FileManager.default.removeItem(at: folder)
        scan.dismissFailure()
        #expect(camera.canCapture)
        holdStill(camera, from: 3)
        await camera.waitUntilIdle()
        #expect(device.photos == 2)
        #expect(camera.hint == .added(1))
    }

    @Test func countsThePagesStillBeingTakenOrProcessed() async {
        camera.shutter()
        camera.shutter()
        #expect(camera.pageCount == 2)
        await camera.waitUntilIdle()
        #expect(camera.pageCount == 2)

        scan.addPhoto(SyntheticPhoto.jpeg(), liveQuad: nil)
        #expect(camera.pageCount == 3)
        await camera.waitUntilIdle()
        #expect(camera.pageCount == 3)
        #expect(scan.scan.pages.count == 3)
    }

    @Test func showsTheLastPageOnlyOnceEveryPageCapturedIsProcessed() async throws {
        #expect(!camera.canShowLastPage)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(!camera.hasPageInProgress)
        #expect(camera.canShowLastPage)

        let release = await fixture.holdGate()
        camera.shutter()
        #expect(camera.hasPageInProgress)
        #expect(!camera.canShowLastPage)
        try await fixture.waitUntilGateHasWaiting(1)
        #expect(scan.processing == 1)
        #expect(!camera.canShowLastPage)

        await release()
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 2)
        #expect(camera.canShowLastPage)
    }

    @Test func retakeCapturesThePageInViewAgain() async {
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        let old = scan.scan.pages[0].id
        camera.retake(old, of: scan)
        #expect(camera.hint == .retaking(1))
        holdStill(camera, from: 1)
        #expect(camera.pageCount == 1)
        await camera.waitUntilIdle()
        #expect(device.photos == 2)
        #expect(scan.scan.pages.count == 1)
        #expect(scan.scan.pages[0].id != old)
        #expect(camera.hint == .replaced(1))
    }

    @Test func anUnreadablePageStopsTheCameraUntilItIsKept() async throws {
        let (camera, scan) = try await cameraReading { [] }
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        let alert = try #require(camera.alert)
        #expect(alert.title == "Page 1 could not be read")
        #expect(!camera.canCapture)
        turnPage(camera, at: 2)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 1)

        scan.keepPage(alert.id)
        #expect(camera.alert == nil)
        #expect(camera.canCapture)
        turnPage(camera, at: 4)
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 2)
        #expect(camera.alert?.title == "Page 2 could not be read")
    }

    @Test func anUnreadablePageTakenAgainIsReplacedAndWarnedOfAgainOnlyWhenStillUnreadable() async throws {
        let (camera, scan) = try await cameraReading { [] }
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        let first = try #require(camera.alert)
        camera.retake(first.id, of: first.scan)
        #expect(camera.alert == nil)
        holdStill(camera, from: 2)
        #expect(camera.alert == nil, "Not warned of while its new photo is made")
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 1)
        let second = try #require(camera.alert)
        #expect(second.id != first.id)
        #expect(second.title == "Page 1 could not be read")
    }

    @Test func aPhotoThatFailsLeavesThePageToTakeAgain() async throws {
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        let old = scan.scan.pages[0].id
        camera.retake(old, of: scan)
        device.failsPhotos = true
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(camera.hint == .captureFailed)

        device.failsPhotos = false
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 1)
        #expect(scan.scan.pages[0].id != old)
    }

    @Test func theNextCaptureKeepsABlankPage() async throws {
        let (camera, scan) = try await cameraReading(photo: SyntheticPhoto.jpeg(lines: 0)) { [] }
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        #expect(camera.alert?.title == "Page 1 looks blank")
        #expect(camera.canCapture)
        turnPage(camera, at: 2)
        #expect(scan.scan.pages[0].reading == .kept)
        await camera.waitUntilIdle()
        #expect(camera.alert?.title == "Page 2 looks blank")
    }

    @Test func warnsOfAPageOfTheScanBefore() async throws {
        let (camera, scan) = try await cameraReading { [] }
        holdStill(camera, from: 0)
        let next = fixture.scanModel(title: "Next")
        camera.startNext(next)
        await camera.waitUntilIdle()
        await scan.waitUntilIdle()
        let alert = try #require(camera.alert)
        #expect(alert.title == "Page 1 of the last scan could not be read")

        camera.retake(alert.id, of: alert.scan)
        camera.shutter()
        await camera.waitUntilIdle()
        await scan.waitUntilIdle()
        #expect(scan.scan.pages.count == 1)
        #expect(scan.scan.pages[0].id != alert.id)
        #expect(next.scan.pages.isEmpty)
    }

    @Test func doesNotWarnOfThePagesThereBeforeTheCameraOpened() async throws {
        let (camera, scan) = try await cameraReading { [] }
        scan.addPhoto(SyntheticPhoto.jpeg(), liveQuad: nil)
        await scan.waitUntilIdle()
        camera.stop()
        await camera.start(scan: scan)
        #expect(scan.scan.pageAlerts.count == 1)
        #expect(camera.alert == nil)
    }

    @Test func opensToTakeAPageAgain() async throws {
        scan.addPhoto(SyntheticPhoto.jpeg(), liveQuad: nil)
        scan.addPhoto(SyntheticPhoto.jpeg(), liveQuad: nil)
        await scan.waitUntilIdle()
        let old = scan.scan.pages.map(\.id)
        camera.stop()
        await camera.start(scan: scan, retaking: old[0])
        #expect(camera.hint == .retaking(1))
        holdStill(camera, from: 0)
        await camera.waitUntilIdle()
        #expect(scan.scan.pages.count == 2)
        #expect(scan.scan.pages[0].id != old[0])
        #expect(scan.scan.pages[1].id == old[1])
    }

    @Test func aNextScanTakesOnlyTheNextPage() async {
        holdStill(camera, from: 0)
        let next = fixture.scanModel(title: "Next")
        camera.startNext(next)
        #expect(camera.pageCount == 0)
        #expect(!camera.hasPageInProgress)
        #expect(camera.hint == .newScan)

        holdStill(camera, from: 1)
        await camera.waitUntilIdle()
        await scan.waitUntilIdle()
        #expect(device.photos == 1)
        #expect(scan.scan.pages.count == 1)
        #expect(next.scan.pages.isEmpty)

        camera.handle(LiveFrame(quad: nil, imageSize: size, time: 3))
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: 3.5))
        holdStill(camera, from: 4)
        await camera.waitUntilIdle()
        #expect(device.photos == 2)
        #expect(scan.scan.pages.count == 1)
        #expect(next.scan.pages.count == 1)
        #expect(camera.hint == .added(1))
    }

    @Test func hintsHowToFrameThePage() async {
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: 0, lowLight: true))
        #expect(camera.hint == .moreLight)
        camera.handle(LiveFrame(quad: .rect(x: 0.4, y: 0.4, width: 0.1, height: 0.1), imageSize: size, time: 0.1))
        #expect(camera.hint == .moveCloser)
        camera.handle(LiveFrame(quad: .rect(x: 0, y: 0.1, width: 1, height: 0.8), imageSize: size, time: 0.2))
        #expect(camera.hint == .moveFarther)
        camera.handle(LiveFrame(quad: page, imageSize: size, time: 0.3, lowLight: true))
        #expect(camera.hint == .holdStill)
        #expect(camera.locks == 1)
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: 0.8))
        camera.handle(LiveFrame(quad: page, imageSize: size, time: 0.9))
        #expect(camera.locks == 2)
    }

    @Test func asksToCleanASmudgedLens() {
        camera.handleSmudge(0.89)
        #expect(camera.hint == .pointAtPage)
        camera.handleSmudge(0.9)
        #expect(camera.hint == .cleanLens)
        camera.handle(LiveFrame(quad: page, imageSize: size, time: 0))
        #expect(camera.hint == .cleanLens)
        camera.handleSmudge(0.2)
        #expect(camera.hint == .holdStill)
    }

    @Test func hintsWhatMattersMostFirst() async {
        camera.handleSmudge(1)
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: 0, lowLight: true))
        #expect(camera.hint == .cleanLens)
        camera.handle(LiveFrame(quad: .rect(x: 0, y: 0.1, width: 1, height: 0.8), imageSize: size, time: 0.1))
        #expect(camera.hint == .moveFarther)

        device.failsPhotos = true
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(camera.hint == .captureFailed)
    }

    @Test(arguments: [(true, false, CameraModel.Access.denied), (true, true, .granted), (false, true, .unavailable)])
    func asksForTheCamera(available: Bool, granted: Bool, access: CameraModel.Access) async {
        let device = FakeCamera()
        device.isAvailable = available
        device.isAuthorized = false
        device.grantsAccess = granted
        let camera = CameraModel(device: device, settings: fixture.settings)
        await camera.start(scan: fixture.scanModel())
        #expect(camera.access == access)
        #expect(device.isRunning == (access == .granted))
    }

    @Test func ignoresFramesAndTheShutterOnceStopped() async {
        camera.stop()
        holdStill(camera, from: 0)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(device.photos == 0)
        #expect(camera.quad == nil)
    }

    @Test func capturesNothingWhilePaused() async {
        camera.isPaused = true
        holdStill(camera, from: 0)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(device.photos == 0)

        camera.isPaused = false
        holdStill(camera, from: 2)
        await camera.waitUntilIdle()
        #expect(device.photos == 1)
    }

    @Test func saysWhenTheCameraIsInterruptedAndCapturesNothing() async {
        camera.handle(LiveFrame(quad: page, imageSize: size, time: 0))
        camera.handleInterruption(true)
        #expect(camera.hint == .cameraUnavailable)
        #expect(camera.quad == nil)
        #expect(!camera.canCapture)
        holdStill(camera, from: 1)
        camera.shutter()
        await camera.waitUntilIdle()
        #expect(device.photos == 0)

        camera.handleInterruption(false)
        #expect(camera.canCapture)
        holdStill(camera, from: 3)
        await camera.waitUntilIdle()
        #expect(device.photos == 1)
    }

    @Test func forgetsWhatTheLastSessionSawWhenStartedAgain() async {
        camera.handleSmudge(1)
        camera.handle(LiveFrame(quad: page, imageSize: size, time: 0, lowLight: true))
        camera.handleInterruption(true)
        camera.stop()
        await camera.start(scan: scan)
        #expect(camera.quad == nil)
        #expect(camera.hint == .pointAtPage)
    }

    /// A camera started on a new scan whose photos read as these lines.
    private func cameraReading(photo: Data = SyntheticPhoto.jpeg(), _ lines: @escaping @Sendable () -> [TextLine]) async throws -> (CameraModel, ScanModel) {
        let fixture = try Fixture { _ in lines() }
        fixtures.append(fixture)
        let device = FakeCamera()
        device.photo = photo
        let camera = CameraModel(device: device, settings: fixture.settings)
        let scan = fixture.scanModel()
        await camera.start(scan: scan)
        return (camera, scan)
    }

    /// The page leaves, then another one is held still.
    private func turnPage(_ camera: CameraModel, at time: TimeInterval) {
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: time))
        camera.handle(LiveFrame(quad: nil, imageSize: size, time: time + 0.5))
        holdStill(camera, from: time + 0.6)
    }

    /// Frames of the same page for one second.
    private func holdStill(_ camera: CameraModel, from start: TimeInterval) {
        for step in 0...10 {
            camera.handle(LiveFrame(quad: page, imageSize: size, time: start + Double(step) * 0.1))
        }
    }
}
