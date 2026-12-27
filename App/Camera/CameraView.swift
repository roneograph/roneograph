import AVFoundation
import AVKit
import ScannerKit
import ScannerModels
import SwiftUI

struct CameraView: View {
    let camera: CameraModel
    let session: AVCaptureSession
    let scan: ScanModel
    /// The page of the scan the camera opened to take again.
    let retaking: UUID?
    let close: () -> Void
    let done: () -> Void
    /// Keeps the pages taken as one scan and returns the new one the next pages go to.
    let next: () -> ScanModel
    @State private var flashOverlay = false
    @State private var shownPage: CapturedPage?
    /// The name of the scan when the camera opened on a scan that already had pages.
    @State private var addingTo: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.access == .denied || camera.access == .unavailable {
                deniedView
                VStack {
                    HStack { closeButton; Spacer() }
                    Spacer()
                }
                .padding()
            } else {
                PreviewView(session: session).ignoresSafeArea()
                QuadOverlay(quad: camera.quad, imageSize: camera.imageSize, state: camera.state).ignoresSafeArea()
                Color.white.opacity(flashOverlay ? 0.7 : 0).ignoresSafeArea().allowsHitTesting(false)
                VStack(spacing: 12) {
                    topBar
                    if let alert = camera.alert, alert.page.problem == .blank {
                        BlankPageBanner(alert: alert) {
                            shownPage = CapturedPage(scan: alert.scan, id: alert.id)
                        } delete: {
                            alert.scan.deleteCapturedPage(alert.id)
                        } keep: {
                            alert.scan.keepPage(alert.id)
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    } else {
                        hint
                    }
                    Spacer()
                    if let addingTo {
                        Text("Adding to \(Text(addingTo).bold())")
                            .font(.footnote)
                            .lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    bottomBar
                }
                .padding()
            }
            if let alert = camera.alert, alert.page.problem == .unreadable {
                UnreadablePageCard(alert: alert) {
                    camera.retake(alert.id, of: alert.scan)
                } keep: {
                    alert.scan.keepPage(alert.id)
                }
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: camera.alert)
        .signals([camera.alert?.page].compactMap(\.self), title: camera.alert?.title)
        .onAppear {
            if !scan.scan.pages.isEmpty { addingTo = scan.scan.title }
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await camera.start(scan: scan, retaking: retaking) }
        .onDisappear {
            camera.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .active
        }
        .onChange(of: shownPage == nil) { _, isHidden in camera.isPaused = !isHidden }
        .onChange(of: camera.captures) {
            withAnimation(.easeOut(duration: 0.08)) { flashOverlay = true }
            withAnimation(.easeIn(duration: 0.3).delay(0.08)) { flashOverlay = false }
        }
        .task(id: camera.hint) {
            // A hint is read out once it settles, not on every flicker of the page outline.
            guard (try? await Task.sleep(for: .seconds(0.8))) != nil else { return }
            AccessibilityNotification.Announcement(camera.hint.text).post()
        }
        .sensoryFeedback(.impact, trigger: camera.captures)
        .sensoryFeedback(.selection, trigger: camera.locks)
        .onCameraCaptureEvent(isEnabled: camera.canCapture) { event in
            if event.phase == .ended { camera.shutter() }
        }
        .sheet(item: $shownPage) { page in
            CapturedPageView(scan: page.scan, id: page.id) { camera.retake(page.id, of: page.scan) }
                .presentationDetents([.large])
        }
        .failureAlert(of: scan, isFrontmost: shownPage == nil)
    }

    private var topBar: some View {
        HStack {
            closeButton
            Spacer()
            Button("Flash", systemImage: camera.flash.systemImage) { camera.flash = camera.flash.next }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityValue(String(describing: camera.flash))
            Button(camera.autoCapture ? "Auto" : "Manual") { camera.autoCapture.toggle() }
                .buttonStyle(.glass)
                .fontWeight(.semibold)
                .accessibilityLabel("Auto capture")
                .accessibilityValue(camera.autoCapture ? "On" : "Off")
                .accessibilityInputLabels(["Auto", "Manual", "Auto capture"])
        }
        .controlSize(.large)
    }

    private var closeButton: some View {
        Button("Close", systemImage: "xmark") {
            camera.stop()
            close()
        }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
    }

    private var hint: some View {
        Label {
            Text(camera.hint.text)
        } icon: {
            if let image = camera.hint.systemImage { Image(systemName: image) }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(hintBackground, in: Capsule())
        .foregroundStyle(isRetaking ? .black : .white)
        .animation(.default, value: camera.hint)
    }

    private var isRetaking: Bool {
        if case .retaking = camera.hint { true } else { false }
    }

    private var hintBackground: AnyShapeStyle {
        if isRetaking { return AnyShapeStyle(Color(.warningFill)) }
        return camera.hint == .holdStill ? AnyShapeStyle(.tint.opacity(0.9)) : AnyShapeStyle(.black.opacity(0.6))
    }

    private var bottomBar: some View {
        HStack(alignment: .shutter) {
            Button {
                shownPage = scan.scan.pages.last.map { CapturedPage(scan: scan, id: $0.id) }
            } label: {
                PageStack(scan: scan, count: camera.pageCount, isWaiting: camera.hasPageInProgress)
            }
            .disabled(!camera.canShowLastPage)
            .alignmentGuide(.shutter) { $0[VerticalAlignment.center] }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(camera.pageCount.counted("page"))
            .accessibilityValue(camera.hasPageInProgress ? "Processing" : "")

            Button(action: camera.shutter) {
                ZStack {
                    Circle().stroke(.white.opacity(0.4), lineWidth: 4)
                    Circle().trim(from: 0, to: camera.progress).stroke(.tint, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    Circle().fill(.white).padding(8)
                }
                .frame(width: 72, height: 72)
            }
            .disabled(!camera.canCapture)
            .alignmentGuide(.shutter) { $0[VerticalAlignment.center] }
            .accessibilityLabel("Capture")

            VStack(alignment: .trailing, spacing: 12) {
                Button("New Scan") {
                    addingTo = nil
                    camera.startNext(next())
                }
                .buttonStyle(.glass)
                .accessibilityHint("Keeps these pages as one document and scans the next one.")
                Button("Done") {
                    camera.stop()
                    done()
                }
                .buttonStyle(.glassProminent)
                .alignmentGuide(.shutter) { $0[VerticalAlignment.center] }
            }
            .controlSize(.large)
            .fontWeight(.semibold)
            .opacity(camera.pageCount == 0 ? 0 : 1)
            .disabled(camera.pageCount == 0)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private var deniedView: some View {
        if camera.access == .unavailable {
            ContentUnavailableView("No camera", systemImage: "camera", description: Text("Roneograph needs an iPhone camera to scan pages."))
        } else {
            accessOffView
        }
    }

    private var accessOffView: some View {
        ContentUnavailableView {
            Label("Camera access is off", systemImage: "camera")
        } description: {
            Text("Roneograph needs the camera to scan pages.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.glassProminent)
        }
    }
}

private extension VerticalAlignment {
    /// The middle of the shutter, which the page stack and Done line up with, New Scan going above Done.
    enum Shutter: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    static let shutter = VerticalAlignment(Shutter.self)
}

private struct PageStack: View {
    let scan: ScanModel
    let count: Int
    let isWaiting: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let page = scan.scan.pages.last {
                PageImage(url: scan.previewURL(of: page), revision: page.revision)
                    .frame(width: 48, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                RoundedRectangle(cornerRadius: 4).fill(.white.opacity(count > 0 ? 0.3 : 0.12)).frame(width: 48, height: 60)
            }
            if isWaiting {
                ProgressView().tint(.white).frame(width: 48, height: 60)
            }
            if count > 0 {
                Text("\(count)")
                    .font(.caption.bold()).foregroundStyle(.white)
                    .frame(minWidth: 22, minHeight: 22).background(.tint, in: Circle())
                    .offset(x: 8, y: -8)
            }
        }
    }
}

private struct CapturedPage: Identifiable {
    let scan: ScanModel
    let id: UUID
}

/// A page captured, to keep it, take it again or delete it.
private struct CapturedPageView: View {
    let scan: ScanModel
    let id: UUID
    let retake: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var page: ScanPage? { scan.scan.pages.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            Group {
                if let page {
                    VStack(spacing: 12) {
                        if let alert { PageWarning(title: alert.title, advice: alert.problem.advice) {} }
                        PageImage(url: scan.previewURL(of: page), revision: page.revision)
                    }
                    .padding()
                }
            }
            .navigationTitle(scan.number(of: id).map { "Page \($0)" } ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .failureAlert(of: scan)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep") {
                        scan.keepPage(id)
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if scan.canDeleteCapturedPage {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            scan.deleteCapturedPage(id)
                            dismiss()
                        }
                    }
                    Spacer()
                    Button("Retake", systemImage: "camera") {
                        retake()
                        dismiss()
                    }
                }
            }
        }
    }

    private var alert: PageAlert? { scan.scan.pageAlerts.first { $0.id == id } }
}

struct QuadOverlay: View {
    let quad: Quad?
    let imageSize: CGSize
    let state: CaptureTrigger.State

    var body: some View {
        Canvas { context, size in
            guard let quad else { return }
            let mapping = ImageViewMapping(imageSize: imageSize, viewSize: size)
            var path = Path()
            path.addLines(quad.corners.map(mapping.viewPoint(for:)))
            path.closeSubpath()
            switch state {
            case .waitingForNextPage:
                context.stroke(path, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5, dash: [8, 7]))
            case .pageCutOff, .pageTooSmall:
                context.stroke(path, with: .color(.orange), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            default:
                context.fill(path, with: .color(.accentColor.opacity(0.2)))
                context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
        .animation(.linear(duration: 0.08), value: quad)
    }
}

struct PreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = previewLayer.connection, connection.videoRotationAngle != 90, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }
}
