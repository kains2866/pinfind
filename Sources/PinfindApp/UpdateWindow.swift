import AppKit
import Combine

private final class UpdateView: FlippedView {
    private let model: UpdateManager
    private let icon = NSImageView()
    private let heading = NSTextField()
    private let dismiss = SearchIconButton(symbol: "xmark.circle.fill", size: 18)
    private let topLine = SeparatorView(), bottomLine = SeparatorView()
    private let notes = UpdateNotes(frame: .zero)
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator(), progress = NSProgressIndicator()
    private let amount = Theme.label(14, .medium, .labelColor)
    private let percentage = Theme.label(11.5, .regular, Theme.Ink.glassDetail)
    private let footer = UpdateFooter(frame: .zero)

    init(model: UpdateManager) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 440, height: 270))
        let surface = PanelSurface(snapshot: model.snapshot)
        surface.frame = bounds; surface.autoresizingMask = [.width, .height]
        icon.contentTintColor = .secondaryLabelColor; icon.setAccessibilityElement(false)
        heading.cell = CenteredSearchCell(textCell: "")
        heading.font = .systemFont(ofSize: 21); heading.textColor = .labelColor
        heading.isEditable = false; heading.isSelectable = false; heading.isBordered = false; heading.drawsBackground = false
        heading.setAccessibilityRole(.staticText)
        dismiss.onPress = model.dismiss; dismiss.setAccessibilityIdentifier("update.dismiss")
        detail.font = .systemFont(ofSize: 14, weight: .medium); detail.textColor = .secondaryLabelColor
        spinner.style = .spinning; spinner.controlSize = .regular; spinner.isDisplayedWhenStopped = false
        progress.isHidden = true; progress.isIndeterminate = false; progress.maxValue = 1; progress.controlSize = .small
        progress.setAccessibilityIdentifier("update.progress")
        percentage.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular); percentage.alignment = .right
        [surface, heading, icon, dismiss, topLine, notes, spinner, detail, amount, percentage, progress, bottomLine, footer].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var title: String {
        switch model.state {
        case .latest: return L10n.text("update.latest.title")
        case .unpublished: return L10n.local("尚无正式版", "No Release Available")
        case .available: return L10n.text("update.available.title")
        case .failed: return model.release == nil ? L10n.local("检查更新失败", "Update Check Failed") : L10n.local("更新未完成", "Update Failed")
        case .transfer(.checking): return L10n.local("正在准备下载…", "Preparing Download…")
        case .transfer(.downloading): return L10n.text("update.downloading")
        case .transfer(.verifying): return L10n.local("正在验证更新…", "Verifying Update…")
        case .transfer(.ready): return L10n.local("更新已验证", "Update Verified")
        case .transfer(.blocked), .transfer(.retryQuit): return L10n.local("正在等待退出", "Waiting to Quit")
        case .transfer(.cancelling): return L10n.local("正在取消…", "Cancelling…")
        case .transfer(.installing): return L10n.text("update.installing")
        default: return L10n.local("正在检查更新…", "Checking for Updates…")
        }
    }
    private var message: String {
        switch model.state {
        case .latest:
            return model.automatic ? L10n.text("update.latest.body") : L10n.local("自动检查已关闭，可在「设置 → 关于」中开启。", "Automatic checks are off. You can enable them in Settings → About.")
        case .unpublished: return L10n.local("GitHub 上还没有可下载的 Pinfind 正式版。", "There is no stable Pinfind release on GitHub yet.")
        case .failed:
            return model.release == nil
                ? L10n.local("无法获取或确认 GitHub 发布信息。请稍后重试。", "Couldn’t retrieve or validate the release on GitHub. Try again later.")
                : L10n.local("未能下载、验证或安装更新。已保留当前版本。", "The update could not be downloaded, verified or installed. Your version is unchanged.")
        case .transfer(.blocked(let reason)): return explanation(reason)
        case .transfer(.retryQuit): return model.blocker().map(explanation) ?? L10n.local("已安排安装。退出 Pinfind 即可完成更新。", "Installation is scheduled. Quit Pinfind to finish updating.")
        case .transfer(.ready): return L10n.local("确认后，Pinfind 将退出并安装更新，随后自动重新打开。", "Pinfind will quit, install the update, then reopen automatically.")
        case .transfer(.downloading): return L10n.local("安装前会再次请你确认。", "You’ll be asked to confirm before installation.")
        case .transfer(.cancelling): return L10n.local("等待当前步骤安全结束。", "Waiting for the current step to finish safely.")
        case .transfer(.installing): return L10n.local("安装后将重新打开 Pinfind。", "Pinfind will reopen after installation.")
        case .transfer(.checking): return L10n.local("正在核对版本和更新包信息。", "Checking the version and update package details.")
        case .transfer(.verifying): return L10n.local("正在检查更新包的完整性和签名。", "Checking the update package and its signature.")
        default: return L10n.local("正在从 GitHub 获取最新正式版。", "Looking up the latest stable release on GitHub.")
        }
    }
    private func explanation(_ reason: UpdateBlocker) -> String {
        switch reason {
        case .draft: return L10n.local("请先处理打开的对话框、未保存的设置或收集篮中超出限制的文字。", "Finish any open dialog, settings edit or unsaved collection text before retrying.")
        case .writing: return L10n.local("导出或写入尚未完成。完成后请重新检查。", "An export or write is in progress. Check again when it finishes.")
        case .indexing: return L10n.local("请等待索引或模型下载完成，然后再试。", "Wait for indexing or model downloads to finish and try again.")
        }
    }
    func refresh(localizing: Bool = false) {
        let downloading: Bool
        if case .transfer(.downloading(let fraction)) = model.state {
            progress.doubleValue = fraction
            percentage.stringValue = fraction.formatted(.percent.precision(.fractionLength(0)))
            if let total = model.release?.installation?.length {
                let received = UInt64((Double(total) * fraction).rounded())
                amount.stringValue = "\(received.formatted(.byteCount(style: .file))) / \(total.formatted(.byteCount(style: .file)))"
            } else { amount.stringValue = "" }
            // Keep the current button, hover and keyboard focus while bytes arrive.
            if !progress.isHidden && !localizing { return }
            downloading = true
        } else { downloading = false }
        [progress, amount, percentage].forEach { $0.isHidden = !downloading }
        heading.stringValue = title; progress.setAccessibilityLabel(heading.stringValue)
        dismiss.isHidden = model.state != .available && model.state != .failed
        dismiss.toolTip = L10n.local("关闭", "Close"); dismiss.setAccessibilityLabel(dismiss.toolTip)
        let symbol: String
        switch model.state {
        case .latest, .transfer(.ready): symbol = "checkmark.circle"
        case .failed, .transfer(.blocked): symbol = "exclamationmark.triangle"
        case .unpublished, .transfer(.retryQuit): symbol = "info.circle"
        case .available, .transfer(.downloading): symbol = "arrow.down.circle"
        default: symbol = "arrow.triangle.2.circlepath"
        }
        icon.image = Theme.symbol(symbol, size: 19, weight: .medium)
        switch model.state {
        case .checking, .transfer(.checking), .transfer(.verifying), .transfer(.cancelling), .transfer(.installing):
            spinner.isHidden = false; spinner.startAnimation(nil)
        default: spinner.stopAnimation(nil); spinner.isHidden = true
        }
        notes.isHidden = model.state != .available
        detail.isHidden = !notes.isHidden; detail.stringValue = message
        footer.show(model)
        var height: CGFloat = 270
        if !notes.isHidden, let release = model.release {
            notes.show(release)
            let ideal = Theme.searchHeight + notes.preferredHeight(width: bounds.width) + Theme.footerHeight
            height = min(406, max(height, ideal))
        }
        if bounds.height != height { window?.setContentSize(NSSize(width: bounds.width, height: height)) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, y = Theme.searchHeight / 2, bottom = bounds.height - Theme.footerHeight
        icon.frame = NSRect(x: 21, y: y - 11, width: 22, height: 22)
        dismiss.frame = NSRect(x: w - 48, y: y - 16, width: 32, height: 32)
        heading.frame = NSRect(x: 53, y: y - 21, width: dismiss.frame.minX - 61, height: 42)
        topLine.frame = NSRect(x: 0, y: Theme.searchHeight, width: w, height: Theme.pixel(self))
        bottomLine.frame = NSRect(x: 0, y: bottom, width: w, height: Theme.pixel(self))
        footer.frame = NSRect(x: 0, y: bottom, width: w, height: Theme.footerHeight)
        let body = NSRect(x: 0, y: Theme.searchHeight, width: w, height: bottom - Theme.searchHeight)
        if !notes.isHidden { notes.frame = body; return }
        let inset = Theme.Space.page, gap: CGFloat = spinner.isHidden ? 0 : 40
        let width = w - 2 * inset - gap
        let height = ceil(detail.sizeThatFits(NSSize(width: width, height: body.height)).height)
        spinner.frame = NSRect(x: inset, y: body.midY - 13, width: 26, height: 26)
        detail.frame = NSRect(x: inset + gap, y: body.midY - height / 2, width: width, height: height)
        if !progress.isHidden {
            amount.frame = NSRect(x: inset, y: body.midY - 34, width: width - 64, height: 20)
            percentage.frame = NSRect(x: w - inset - 64, y: amount.frame.minY, width: 64, height: 20)
            progress.frame = NSRect(x: inset, y: body.midY - 6, width: width, height: 12)
            detail.frame.origin.y = body.midY + 14
        }
    }
}

private final class UpdatePanel: NSPanel {
    var onDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onDismiss?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            cancelOperation(self)
        } else {
            super.keyDown(with: event)
        }
    }
}

final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    private let view: UpdateView
    private var observation: AnyCancellable?
    private var languageObserver: NSObjectProtocol?
    init(model: UpdateManager) {
        view = UpdateView(model: model)
        let panel = UpdatePanel(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = L10n.text("update.check"); panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.onDismiss = { [weak model] in model?.dismiss() }
        super.init(window: panel)
        panel.contentView = view; panel.delegate = self
        view.refresh()
        // Deliver after @Published has stored the new state and its release metadata.
        observation = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.view.refresh() }
        languageObserver = NotificationCenter.default.addObserver(forName: L10n.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.window?.title = L10n.text("update.check")
                self?.view.refresh(localizing: true)
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present(activate: Bool = true) {
        if window?.isVisible == false { window?.center() }
        if activate { window?.makeKeyAndOrderFront(nil) } else { window?.orderFront(nil) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { (sender as? UpdatePanel)?.onDismiss?(); return false }
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }
}
