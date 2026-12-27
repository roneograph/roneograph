import AVFoundation
import CoreImage
import ScannerKit
import ScannerModels
import SwiftUI

@main
struct RoneographApp: App {
    @State private var app: AppModel
    @State private var camera: CameraModel
    private let session: AVCaptureSession

    init() {
        let data = AppData.current
        let store = ScanStore(scansDirectory: data.support.appending(path: "Scans", directoryHint: .isDirectory), documentsDirectory: data.documents, keptDirectory: data.support.appending(path: "Kept Scans", directoryHint: .isDirectory))
        let processor = ScanProcessor(store: store, background: SystemBackgroundActivity())
        let uploader = BackgroundUploader(identifier: data.paperlessIdentifier)
        let tokens = KeychainTokens(service: data.paperlessIdentifier)
        let archiver = Archiver(uploader: uploader, tokens: tokens, directory: data.support.appending(path: "Uploads", directoryHint: .isDirectory), catalogFile: data.support.appending(path: "Paperless.json"), fetch: data.paperlessFetch)
        uploader.archiver = archiver
        let settings = SettingsStore(defaults: data.defaults)
        if let value = data.settings { settings.value = value }
        if data.connectsOwners {
            for owner in settings.value.owners where owner.paperless != nil { try? tokens.setToken("ui-testing", for: owner.id) }
        }
        let app = AppModel(processor: processor, settings: settings, archiver: archiver)
        _app = State(initialValue: app)
        let service = CameraService(extractor: PageExtractor(context: CIContext(options: [.cacheIntermediates: false])))
        session = service.session
        _camera = State(initialValue: CameraModel(device: service, settings: app.settings))
        #if DEBUG
        Self.loadSamplePhotos(into: app)
        Self.openScreen(in: app)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(app: app, camera: camera, session: session)
        }
    }

    #if DEBUG
    /// Scans the photos of a folder, to try the app in the simulator, which has no camera; with RONEOGRAPH_SAMPLE_APPEND, adds them to the newest scan.
    private static func loadSamplePhotos(into app: AppModel) {
        guard let folder = ProcessInfo.processInfo.environment["RONEOGRAPH_SAMPLE_PHOTOS"] else { return }
        let photos = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
        let append = ProcessInfo.processInfo.environment["RONEOGRAPH_SAMPLE_APPEND"]?.isEmpty == false
        let scan = append ? app.scans.first.flatMap { app.model(for: $0.id) } ?? app.startScan() : app.startScan()
        for photo in photos {
            if let data = FileManager.default.contents(atPath: "\(folder)/\(photo)") { scan.addPhoto(data, liveQuad: nil) }
        }
        app.finishCapture(scan)
    }

    /// Opens a screen on launch, for App Store screenshots: RONEOGRAPH_SCREEN=home, review or settings.
    private static func openScreen(in app: AppModel) {
        switch ProcessInfo.processInfo.environment["RONEOGRAPH_SCREEN"] {
        case "home":
            app.path = []
            for scan in app.scans.dropFirst() where scan.sent == nil {
                app.model(for: scan.id)?.markSent(.share)
            }
        case "review": if app.path.isEmpty { app.path = app.scans.first.map { [$0.id] } ?? [] }
        case "settings": app.showingSettings = true
        default: break
        }
    }
    #endif
}

/// The camera screen, which stays up when it goes on with a new scan.
private struct CameraCover: Identifiable {
    let scan: ScanModel
    var id: Int { 0 }
}

struct RootView: View {
    @Bindable var app: AppModel
    let camera: CameraModel
    let session: AVCaptureSession
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $app.path) {
            HomeView(app: app)
                .navigationDestination(for: UUID.self) { id in
                    if let scan = app.model(for: id) {
                        ReviewView(app: app, scan: scan)
                    } else {
                        ContentUnavailableView("This scan is gone", systemImage: "doc")
                    }
                }
        }
        .fullScreenCover(item: Binding { app.camera.map(CameraCover.init) } set: { app.camera = $0?.scan }) { cover in
            CameraView(camera: camera, session: session, scan: cover.scan, retaking: app.retaking, close: app.closeCamera, done: { app.finishCapture(cover.scan) }, next: app.startNextScan)
        }
        .sheet(isPresented: $app.showingSettings) {
            SettingsView(app: app, settings: app.settings)
        }
        .onChange(of: scenePhase) { _, phase in
            app.setActive(phase == .active)
        }
        .task { await app.readPaperless(unlessReadWithin: AppModel.paperlessObjectsLifetime) }
    }
}
