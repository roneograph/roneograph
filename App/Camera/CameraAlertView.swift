import ScannerKit
import ScannerModels
import SwiftUI

/// Over the camera, which waits: an unreadable page, large enough to tell a blur from a drawing, to take again or keep.
struct UnreadablePageCard: View {
    let alert: CameraAlert
    let retake: () -> Void
    let keep: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 0) {
                VStack(spacing: 2) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.title).padding(.bottom, 4).accessibilityHidden(true)
                    Text(alert.title).font(.title3.bold())
                    Text(alert.page.problem.advice).font(.subheadline)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.black)
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Color(.warningFill))
                .accessibilityElement(children: .combine)
                CapturedPageImage(alert: alert)
                    .frame(maxHeight: 420)
                    .padding(18)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    Button(action: keep) { Text("Keep").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    Button(action: retake) { Text("Retake").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .fontWeight(.semibold)
                .padding([.horizontal, .bottom], 16)
            }
            .background(Color(white: 0.11))
            .clipShape(RoundedRectangle(cornerRadius: 32))
            .padding(14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// In place of the hint, while the camera goes on: a page that looks blank, to delete or keep; tapping it shows it large, to take it again.
struct BlankPageBanner: View {
    let alert: CameraAlert
    let show: () -> Void
    let delete: () -> Void
    let keep: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Button(action: show) {
                HStack(spacing: 12) {
                    CapturedPageImage(alert: alert)
                        .frame(width: 52, height: 73)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.title).font(.headline)
                        Text("Tap the page to see it or retake it.").font(.subheadline)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 8) {
                if alert.scan.canDeleteCapturedPage {
                    Button("Delete", action: delete).buttonStyle(WarningButtonStyle(isProminent: true, fillsWidth: true))
                }
                Button("Keep", action: keep).buttonStyle(WarningButtonStyle(fillsWidth: true))
            }
        }
        .foregroundStyle(.black)
        .padding(14)
        .background(Color(.warningFill), in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.45), radius: 15, y: 8)
    }
}

private struct CapturedPageImage: View {
    let alert: CameraAlert

    var body: some View {
        if let page = alert.scan.scan.pages.first(where: { $0.id == alert.id }) {
            PageImage(url: alert.scan.previewURL(of: page), revision: page.revision)
        }
    }
}
