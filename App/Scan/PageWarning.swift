import AudioToolbox
import ScannerKit
import ScannerModels
import SwiftUI

/// The orange band that tells which page needs a look, with what can be done about it.
struct PageWarning<Actions: View>: View {
    let title: String
    let advice: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(advice).font(.footnote)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            actions
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color(.warningFill), in: RoundedRectangle(cornerRadius: 20))
    }
}

/// A capsule button on the orange of a warning, filled with black for the main one.
struct WarningButtonStyle: ButtonStyle {
    var isProminent = false
    var fillsWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isProminent ? .white : .black)
            .padding(.horizontal, 15)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 44)
            .background(.black.opacity(isProminent ? 1 : 0.14), in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// Sounds, vibrates and tells VoiceOver when another page needs a look, unless `isSilent`; the sound follows the silent switch.
    func signals(_ alerts: [PageAlert], title: String?, isSilent: Bool = false) -> some View {
        sensoryFeedback(trigger: alerts) { old, new in
            guard !isSilent, let alert = new.first(notIn: old) else { return nil }
            return alert.problem == .blank ? .impact(weight: .light) : .error
        }
        .onChange(of: alerts) { old, new in
            guard !isSilent, let alert = new.first(notIn: old) else { return }
            PageSound.play(for: alert.problem)
            AccessibilityNotification.Announcement(title ?? alert.title).post()
        }
    }
}

private extension [PageAlert] {
    func first(notIn others: Self) -> PageAlert? {
        first { alert in !others.contains { $0.id == alert.id } }
    }
}

/// The notes in App/Sounds, written by tools/page-sounds.py.
@MainActor
private enum PageSound {
    private static let unreadable = load("PageUnreadable")
    private static let blank = load("PageBlank")

    static func play(for problem: PageProblem) {
        AudioServicesPlaySystemSound(problem == .blank ? blank : unreadable)
    }

    private static func load(_ name: String) -> SystemSoundID {
        var sound: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: name, withExtension: "wav") { AudioServicesCreateSystemSoundID(url as CFURL, &sound) }
        return sound
    }
}
