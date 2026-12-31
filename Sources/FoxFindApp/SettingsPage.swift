import AppKit
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case general, index, scope, content, drives, chats, about

    var title: String {
        switch self {
        case .general: return L10n.text("settings.general")
        case .index: return L10n.text("settings.index")
        case .scope: return L10n.local("范围", "Scope")
        case .content: return L10n.local("内容", "Content")
        case .drives: return L10n.local("磁盘", "Drives")
        case .chats: return L10n.local("会话", "Chats")
        case .about: return L10n.local("关于", "About")
        }
    }
}

struct SettingsNavigation: NSViewRepresentable {
    @ObservedObject var model: SettingsModel

    final class Control: NSSegmentedControl {
        weak var model: SettingsModel?
        @objc func choosePage() {
            guard let model, model.pages.indices.contains(selectedSegment) else { return }
            model.selectPage(model.pages[selectedSegment], in: window)
            selectedSegment = model.pages.firstIndex(of: model.page) ?? 0
        }
    }

    func makeNSView(context: Context) -> Control {
        let control = Control(frame: .zero)
        control.controlSize = .large
        control.font = .systemFont(ofSize: 12.5, weight: .medium)
        control.segmentDistribution = .fill
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { control.borderShape = .capsule }
        #endif
        control.trackingMode = .selectOne
        control.setAccessibilityIdentifier("settings.navigation")
        control.target = control; control.action = #selector(Control.choosePage)
        return control
    }

    func updateNSView(_ control: Control, context: Context) {
        control.model = model
        control.setAccessibilityLabel(L10n.text("panel.settings"))
        if control.segmentCount != model.pages.count { control.segmentCount = model.pages.count }
        for (index, page) in model.pages.enumerated() where control.label(forSegment: index) != page.title {
            control.setLabel(page.title, forSegment: index)
        }
        control.selectedSegment = model.pages.firstIndex(of: model.page) ?? 0
    }
}
