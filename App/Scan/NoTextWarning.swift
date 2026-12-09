import SwiftUI

/// Says that no text could be read on a page with something on it, as on a blurred photo.
struct NoTextWarning: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .foregroundStyle(Color(.warning))
    }
}

/// Marks a page thumbnail on which no text could be read.
struct NoTextBadge: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption.bold())
            .foregroundStyle(Color(.warning))
            .padding(5)
            .background(.background, in: Circle())
            .accessibilityHidden(true)
    }
}
