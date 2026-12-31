import AppKit
import SwiftUI

final class AppearancePreferences: ObservableObject {
    enum Mode: String, CaseIterable {
        case light, dark, system

        var name: String {
            switch self {
            case .light: return L10n.local("浅色", "Light")
            case .dark: return L10n.local("深色", "Dark")
            case .system: return L10n.local("跟随系统", "System")
            }
        }
        var appearance: NSAppearance? {
            switch self {
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            case .system: return nil
            }
        }
    }
    static let shared = AppearancePreferences()
    static let defaultStrength = 0.6
    @Published private(set) var mode: Mode
    @Published private(set) var strength: Double
    private let defaults: UserDefaults
    private weak var application: NSApplication?
    let accent = NSColor(srgbRed: 0.025, green: 0.39, blue: 0.87, alpha: 1)
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = Mode(rawValue: defaults.string(forKey: "appearance.mode") ?? "") ?? .light
        let saved = defaults.object(forKey: "appearance.glassStrength") as? Double
        strength = saved.flatMap { (0...1).contains($0) ? $0 : nil } ?? Self.defaultStrength
    }
    func apply(to app: NSApplication) {
        application = app
        app.appearance = mode.appearance
    }
    func select(_ value: Mode) {
        guard mode != value else { return }
        mode = value
        defaults.set(value.rawValue, forKey: "appearance.mode")
        application?.appearance = value.appearance
    }
    func setStrength(_ value: Double) {
        guard value.isFinite else { return }
        let clamped = min(1, max(0, value))
        guard strength != clamped else { return }
        strength = clamped
        defaults.set(clamped, forKey: "appearance.glassStrength")
    }
    #if DEBUG
    static func color(_ raw: String) -> NSColor? {
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    #endif
    static func luminance(_ color: NSColor) -> Double {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ value: CGFloat) -> Double { let x = Double(value); return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.redComponent) + 0.7152 * channel(c.greenComponent) + 0.0722 * channel(c.blueComponent)
    }
    static func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let x = luminance(a), y = luminance(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    static func foreground(on color: NSColor) -> NSColor {
        contrast(.black, color) > contrast(.white, color) ? .black : .white
    }
}

struct AppearanceSettingsView: View {
    // Keep continuous slider updates in this two-row view, outside SettingsForm.
    @ObservedObject private var model: AppearancePreferences
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    init(model: AppearancePreferences = .shared) { self.model = model }

    var body: some View {
        let appearance = L10n.local("外观", "Appearance")
        let strength = L10n.local("液态玻璃强度", "Liquid Glass intensity")
        let opaque = reduceTransparency || contrast == .increased || Theme.Surface.opaque
        let reason = contrast == .increased ? L10n.local("已增强对比度", "Increased contrast")
                                            : L10n.local("已降低透明度", "Reduced transparency")
        let value = opaque ? reason : model.strength.formatted(.percent.precision(.fractionLength(0)))
        SettingsGroup(rows: true) {
            HStack {
                SettingsOptionLabel(appearance, symbol: "circle.lefthalf.filled").accessibilityHidden(true)
                Spacer()
                Picker(appearance, selection: Binding(get: { model.mode }, set: { mode in
                    // AppKit can deliver the segment action during a SwiftUI update.
                    // Change the whole application's appearance after that transaction.
                    DispatchQueue.main.async { [model] in model.select(mode) }
                })) {
                    ForEach(AppearancePreferences.Mode.allCases, id: \.self) { mode in
                        Text(mode.name).tag(mode)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(width: 244, height: 32)
                .accessibilityIdentifier("settings.appearance")
            }
            .frame(minHeight: 48)
            HStack {
                SettingsOptionLabel(strength, symbol: "drop.halffull").accessibilityHidden(true)
                Spacer()
                HStack(spacing: Theme.Space.small) {
                    GlassStrengthSlider(model: model, label: strength, value: value, disabled: opaque)
                    Text(value).font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(Color(nsColor: Theme.Ink.secondary))
                        .fixedSize().frame(minWidth: 36, alignment: .trailing).accessibilityHidden(true)
                }
                .frame(width: 244, height: 28)
            }
            .frame(minHeight: 48).overlay(alignment: .top) { Divider().padding(.leading, 30) }
        }
    }
}

// Continuous tracking avoids the 101 tick marks of a stepped SwiftUI slider on macOS.
private struct GlassStrengthSlider: NSViewRepresentable {
    let model: AppearancePreferences
    let label: String, value: String
    let disabled: Bool

    final class Control: NSSlider {
        var didChange: ((Double) -> Void)?
        @objc func changed() { didChange?(doubleValue.rounded() / 100) }
    }
    func makeNSView(context: Context) -> Control {
        let control = Control(frame: .zero)
        control.controlSize = .large
        control.minValue = 0; control.maxValue = 100; control.isContinuous = true
        control.target = control; control.action = #selector(Control.changed)
        control.setAccessibilityIdentifier("settings.glassStrength")
        return control
    }
    func updateNSView(_ control: Control, context: Context) {
        control.didChange = model.setStrength
        control.isEnabled = !disabled
        control.doubleValue = model.strength * 100
        control.setAccessibilityLabel(label); control.setAccessibilityValueDescription(value)
    }
}
