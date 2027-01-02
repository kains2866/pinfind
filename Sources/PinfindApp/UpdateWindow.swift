import AppKit
import SwiftUI

struct UpdateView: View {
    @ObservedObject var model: UpdateManager
    @Environment(\.openURL) private var openURL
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
    var body: some View {
        let offer = model.state == .available ? model.release : nil
        let expanded = offer.map { !$0.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        VStack(alignment: .leading, spacing: Theme.Space.group) {
            header
            if let release = offer {
                UpdateNotes(release: release, chinese: L10n.chinese)
            } else {
                SettingsGroup {
                    if case .transfer(.downloading(let progress)) = model.state {
                        downloadProgress(progress)
                    } else {
                        HStack(spacing: Theme.Space.control) {
                            statusIcon.accessibilityHidden(true)
                            Text(message).font(.body).lineSpacing(2).foregroundStyle(Color(nsColor: Theme.Ink.body))
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(minHeight: 44)
                    }
                }.frame(maxHeight: .infinity)
            }
            HStack(spacing: Theme.Space.small) { controls }
                .buttonStyle(SettingsButtonStyle(minHeight: Theme.Control.footerHeight))
        }.padding(Theme.Space.page).frame(width: 440, height: expanded ? 406 : 270)
            .background(PanelBackground(snapshot: model.snapshot).allowsHitTesting(false))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Surface.windowRadius, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: Theme.Space.control) {
            if let icon = FunctionalIcons.art("pinfind") {
                Image(nsImage: icon).resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: Theme.Space.small) {
                    Text(verbatim: "Pinfind \(model.runningVersion)")
                    if let release = model.release {
                        Image(systemName: "arrow.right").font(.caption).accessibilityLabel(L10n.local("更新至", "to"))
                        Text(verbatim: release.version).fontWeight(.semibold)
                    }
                }.font(.body).monospacedDigit().foregroundStyle(Color(nsColor: Theme.Ink.secondary))
                    .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            if model.state == .available || model.state == .failed {
                Button(L10n.local("关闭", "Close"), systemImage: "xmark", action: model.dismiss)
                    .labelStyle(.iconOnly).buttonStyle(GlassActionStyle(height: 28, circular: true))
                    .help(L10n.local("关闭", "Close")).accessibilityIdentifier("update.dismiss")
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch model.state {
        case .latest, .transfer(.ready):
            Image(systemName: model.state == .latest ? "checkmark.circle" : "checkmark.shield").font(.title2)
        case .failed, .transfer(.blocked):
            Image(systemName: "exclamationmark.triangle").font(.title2)
        case .unpublished, .transfer(.retryQuit):
            Image(systemName: "info.circle").font(.title2)
        default: ProgressView().controlSize(.small)
        }
    }

    private func downloadProgress(_ progress: Double) -> some View {
        let percent = progress.formatted(.percent.precision(.fractionLength(0)))
        return VStack(spacing: Theme.Space.control) {
            HStack {
                if let total = model.release?.installation?.length {
                    let received = UInt64((Double(total) * progress).rounded())
                    Text(verbatim: "\(received.formatted(.byteCount(style: .file))) / \(total.formatted(.byteCount(style: .file)))")
                        .foregroundStyle(Color(nsColor: Theme.Ink.body))
                }
                Spacer()
                Text(percent).fontWeight(.semibold).accessibilityHidden(true)
            }.monospacedDigit()
            ProgressView(value: progress).tint(Color(nsColor: Theme.accent))
                .accessibilityLabel(title).accessibilityValue(percent).accessibilityIdentifier("update.progress")
        }
    }

    private let primary = GlassActionStyle(emphasis: .primary, height: Theme.Control.footerHeight)

    @ViewBuilder private var controls: some View {
        switch model.state {
        case .available:
            Button(L10n.text("update.skip"), action: model.skip).accessibilityIdentifier("update.skip")
            Spacer()
            Button(model.canInstall ? L10n.text("update.install") : L10n.local("下载 DMG", "Download DMG"),
                   systemImage: "arrow.down.circle", action: model.install)
                .buttonStyle(primary).accessibilityIdentifier("update.install")
        case .failed:
            Button(model.release == nil ? L10n.text("about.releases") : L10n.local("下载 DMG", "Download DMG"), systemImage: "arrow.up.right") {
                openURL(model.release?.download ?? PinfindRelease.releases)
            }
            Spacer()
            Button(L10n.text("action.retry"), systemImage: "arrow.clockwise") { model.check() }
                .buttonStyle(primary).accessibilityIdentifier("update.retry")
        case .transfer(.installing), .transfer(.cancelling):
            EmptyView()
        case .transfer(.ready), .transfer(.blocked), .transfer(.retryQuit):
            if model.state != .transfer(.retryQuit) { cancelButton }
            Spacer()
            Button(confirmTitle, systemImage: "arrow.clockwise", action: model.confirm)
                .buttonStyle(primary).accessibilityIdentifier("update.confirm")
        case .transfer, .checking:
            if case .transfer(.downloading) = model.state {
                Text(L10n.local("安装前会再次请你确认。", "You’ll be asked to confirm before installation."))
                    .font(.callout).foregroundStyle(Color(nsColor: Theme.Ink.secondary))
            }
            Spacer(); cancelButton
        default:
            Spacer()
            Button(L10n.local("关闭", "Close"), action: model.dismiss)
                .buttonStyle(primary).accessibilityIdentifier("update.close")
        }
    }
    private var cancelButton: some View {
        Button(L10n.text("action.cancel"), action: model.cancel).accessibilityIdentifier("update.cancel")
    }
    private var confirmTitle: String {
        if case .transfer(.blocked) = model.state { return L10n.local("重新检查", "Check Again") }
        return L10n.local("退出并更新", "Quit and Update")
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
    private let model: UpdateManager
    private var languageObserver: NSObjectProtocol?
    init(model: UpdateManager) {
        self.model = model
        let panel = UpdatePanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 270), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = L10n.text("update.check"); panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.onDismiss = { [weak model] in model?.dismiss() }
        super.init(window: panel)
        panel.contentViewController = NSHostingController(rootView: UpdateView(model: model)); panel.delegate = self
        languageObserver = NotificationCenter.default.addObserver(forName: L10n.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.window?.title = L10n.text("update.check")
                self?.model.objectWillChange.send()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present(activate: Bool = true) {
        if window?.isVisible == false { window?.center() }
        if activate { window?.makeKeyAndOrderFront(nil) } else { window?.orderFront(nil) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { model.dismiss(); return false }
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }
}
