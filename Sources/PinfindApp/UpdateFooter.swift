import AppKit

final class UpdateFooter: FlippedView {
    private let version = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let secondary = ChromeButton("", style: .plain, size: 11.5, weight: .regular)
    private let action = ToolbarButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        version.lineBreakMode = .byTruncatingMiddle
        action.font = .systemFont(ofSize: 11.5, weight: .medium)
        [version, secondary, action].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ model: UpdateManager) {
        version.stringValue = "Pinfind " + model.runningVersion + (model.release.map { " → " + $0.version } ?? "")
        version.toolTip = version.stringValue; version.setAccessibilityLabel(version.stringValue)
        for button in [secondary, action] {
            button.isHidden = true; button.onPress = nil; button.hovered = false
        }
        func configure(_ button: ChromeButton, _ id: String, _ title: String, _ handler: @escaping () -> Void) {
            button.title = title; button.onPress = handler; button.isHidden = false
            button.setAccessibilityIdentifier("update." + id); button.setAccessibilityLabel(title)
            button.toolTip = title; button.needsLayout = true
        }
        action.active = true
        let dmg = L10n.local("下载 DMG", "Download DMG")
        switch model.state {
        case .available:
            configure(secondary, "skip", L10n.text("update.skip"), model.skip)
            action.symbolName = "arrow.down.circle"
            configure(action, "install", model.canInstall ? L10n.text("update.install") : dmg, model.install)
        case .failed:
            let url = model.release?.download ?? PinfindRelease.releases
            configure(secondary, "download", model.release == nil ? L10n.text("about.releases") : dmg) {
                NSWorkspace.shared.open(url)
            }
            action.symbolName = "arrow.clockwise"
            configure(action, "retry", L10n.text("action.retry")) { model.check() }
        case .transfer(.installing), .transfer(.cancelling), .idle:
            break
        case .transfer(.ready), .transfer(.blocked), .transfer(.retryQuit):
            if model.state != .transfer(.retryQuit) {
                configure(secondary, "cancel", L10n.text("action.cancel"), model.cancel)
            }
            let title: String
            if case .transfer(.blocked) = model.state { title = L10n.local("重新检查", "Check Again") }
            else { title = L10n.local("退出并更新", "Quit and Update") }
            action.symbolName = "arrow.clockwise"
            configure(action, "confirm", title, model.confirm)
        case .transfer, .checking:
            configure(secondary, "cancel", L10n.text("action.cancel"), model.cancel)
        case .latest, .unpublished:
            action.symbolName = "xmark"; action.active = false
            configure(action, "close", L10n.local("关闭", "Close"), model.dismiss)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var right = bounds.width - 28 + Theme.Space.small
        for button in [action, secondary] where !button.isHidden {
            let width = button === action ? action.sortWidth : Theme.textWidth(button.title, font: button.font!) + 2 * Theme.Space.small
            button.frame = NSRect(x: right - width, y: bounds.midY - 15, width: width, height: 30)
            right = button.frame.minX - (20 - 2 * Theme.Space.small)
        }
        let height = version.intrinsicContentSize.height
        version.frame = NSRect(x: 26, y: bounds.midY - height / 2, width: max(0, right - 26 - Theme.Space.small), height: height)
    }
}
