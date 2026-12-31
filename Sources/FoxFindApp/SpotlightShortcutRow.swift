import SwiftUI

struct SpotlightShortcutRow: View {
    @ObservedObject var shortcut: SpotlightShortcut
    let duplicate: Bool

    private var note: String {
        if duplicate { return L10n.text("settings.spotlightDuplicate") }
        switch shortcut.state {
        case .off, .active: return L10n.text("settings.spotlightHint")
        case .needsAccess: return L10n.text("settings.spotlightAccess")
        case .suspended, .unavailable: return L10n.text("settings.spotlightUnavailable")
        }
    }

    var body: some View {
        Toggle(isOn: Binding(get: { shortcut.enabled }, set: shortcut.setEnabled)) {
            SettingsOptionLabel(L10n.text("settings.spotlight"), symbol: "magnifyingglass", note: note)
        }
        .toggleStyle(SettingsToggleStyle {
            if shortcut.state == .needsAccess || shortcut.state == .unavailable {
                let access = shortcut.state == .needsAccess
                Button(access ? L10n.text("settings.accessibility") : L10n.text("action.retry"),
                       action: access ? Permissions.openShortcutSettings : shortcut.retry)
                    .buttonStyle(SettingsButtonStyle()).fixedSize().padding(.trailing, Theme.Space.control)
                    .accessibilityIdentifier(access ? "settings.spotlightAccess" : "settings.spotlightRetry")
            }
        })
        .disabled(duplicate && !shortcut.enabled)
        .accessibilityIdentifier("settings.spotlight")
    }
}
