import ScannerKit
import ScannerModels
import SwiftUI

struct ReviewView: View {
    let app: AppModel
    let scan: ScanModel
    @State private var editing: DocumentField?
    @State private var viewedPage: ScanPage?
    /// The page to take again once the page viewer is closed.
    @State private var retaking: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let alert = scan.scan.pageAlerts.first, let title = scan.scan.pageAlerts.title {
                    PageWarning(title: title, advice: alert.problem.advice) {
                        Button("Check") { check(alert) }.buttonStyle(WarningButtonStyle(isProminent: true))
                    }
                    .padding(.top, 8)
                }
                DocumentCard(scan: scan, settings: app.settings) { editing = $0 }
                    .padding(.top, 8)
                PageGrid(scan: scan, open: { viewedPage = $0 }, addPages: { app.camera = scan })
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .refreshingPaperless(if: app.isConnected(scan.owner)) { [app, scan] in await app.readPaperless(of: [scan.owner.id]) }
        .safeAreaBar(edge: .bottom) {
            SendBar(app: app, scan: scan, check: check)
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .background(SwipeBack())
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { app.path = [] } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left")
                        Text("All Scans")
                    }
                }
                .fontWeight(.semibold)
                .accessibilityLabel("All Scans")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { app.startScan() } label: {
                    HStack(spacing: 4) {
                        Text("New Scan")
                        Image(systemName: "arrow.right")
                    }
                }
                .fontWeight(.semibold)
                .accessibilityLabel("New Scan")
                .accessibilityHint("Opens the camera for another document. This one stays ready to send.")
            }
        }
        .task(id: scan.pdfRequest) { await scan.buildPDF() }
        .sheet(item: $editing) { field in
            switch field {
            case .name: NameView(scan: scan)
            case .issuer, .number: DetailTextView(scan: scan, field: field)
            case .comment: CommentView(scan: scan)
            }
        }
        .fullScreenCover(item: $viewedPage, onDismiss: retake) { page in
            PageViewer(scan: scan, selection: page.id) { retaking = $0 }
        }
        .signals(scan.scan.pageAlerts, title: nil, isSilent: app.camera != nil)
        .failureAlert(of: scan, isFrontmost: viewedPage == nil && editing == nil && app.camera == nil)
        .onChange(of: scan.isEmpty && scan.failure == nil) { _, pagesFailed in
            if pagesFailed { app.delete(scan.id) }
        }
    }

    private func check(_ alert: PageAlert) {
        viewedPage = scan.scan.pages.first { $0.id == alert.id }
    }

    private func retake() {
        guard let page = retaking else { return }
        retaking = nil
        app.retake(page, of: scan)
    }
}

/// Hiding the back button turns off swiping back, from the edge or across the page: this turns it on again while the view is in the window.
private struct SwipeBack: UIViewRepresentable {
    func makeUIView(context: Context) -> Enabler { Enabler() }
    func updateUIView(_ view: Enabler, context: Context) {}

    final class Enabler: UIView {
        private var delegates: [PopDelegate] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                for delegate in delegates where delegate.gesture?.delegate === delegate { delegate.gesture?.delegate = delegate.original }
                delegates = []
                return
            }
            var responder: UIResponder? = self
            while let next = responder?.next, !(next is UINavigationController) { responder = next }
            guard delegates.isEmpty, let navigation = responder?.next as? UINavigationController else { return }
            for gesture in [navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer].compactMap(\.self) {
                let delegate = PopDelegate(navigation: navigation, gesture: gesture)
                gesture.delegate = delegate
                delegates.append(delegate)
            }
        }
    }

    final class PopDelegate: NSObject, UIGestureRecognizerDelegate {
        weak var navigation: UINavigationController?
        weak var gesture: UIGestureRecognizer?
        weak var original: UIGestureRecognizerDelegate?

        init(navigation: UINavigationController, gesture: UIGestureRecognizer) {
            self.navigation = navigation
            self.gesture = gesture
            original = gesture.delegate
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let navigation else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }
    }
}

private struct PageGrid: View {
    let scan: ScanModel
    let open: (ScanPage) -> Void
    let addPages: () -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 2), spacing: 16) {
            ForEach(Array(scan.scan.pages.enumerated()), id: \.element.id) { index, page in
                pageButton(page, number: index + 1)
            }
            ForEach(0..<scan.addedPagesProcessing, id: \.self) { _ in
                Rectangle().fill(.quaternary).aspectRatio(Paper.a4.aspectRatio, contentMode: .fit).overlay { ProgressView() }
            }
            Button(action: addPages) {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "plus").font(.title)
                    Text("Add pages").font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(Paper.a4.aspectRatio, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        }
    }

    private func pageButton(_ page: ScanPage, number: Int) -> some View {
        let pages = scan.scan.pages
        return Button { open(page) } label: {
            Color.clear
                .aspectRatio(Paper.a4.aspectRatio, contentMode: .fit)
                .overlay {
                    PageImage(url: scan.previewURL(of: page), revision: page.revision, maximumSize: 600)
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                }
                .overlay(alignment: .bottom) {
                    if let problem = page.problem {
                        Text(problem.title)
                            .font(.footnote.bold())
                            .foregroundStyle(.black)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .background(Color(.warningFill))
                    }
                }
                .overlay {
                    if page.problem != nil { Rectangle().strokeBorder(Color(.warningFill), lineWidth: 4).padding(-4) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(number), \(page.look.title)")
        .accessibilityValue(page.problem?.title ?? "")
        .accessibilityHint("Changes its look, rotates, crops or deletes it")
        .accessibilityActions {
            if number > 1 {
                Button("Move Earlier") { move(page, by: -1) }
            }
            if number < pages.count {
                Button("Move Later") { move(page, by: 1) }
            }
        }
        .draggable(page.id.uuidString) {
            PageImage(url: scan.previewURL(of: page), revision: page.revision, maximumSize: 300).frame(width: 120)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            withAnimation { scan.movePage(id, to: page.id) }
            return true
        }
    }

    private func move(_ page: ScanPage, by offset: Int) {
        let pages = scan.scan.pages
        guard let index = pages.firstIndex(where: { $0.id == page.id }), pages.indices.contains(index + offset) else { return }
        withAnimation { scan.movePage(page.id, to: pages[index + offset].id) }
    }
}
