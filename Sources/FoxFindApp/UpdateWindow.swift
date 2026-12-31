import AppKit
import SwiftUI

struct UpdateView: View {
    @ObservedObject var model: UpdateManager
    @Environment(\.openURL) private var openURL
    private var title: String {
        switch model.state {
        case .latest: return L10n.text("update.latest.title")
        case .unpublished: return L10n.local("尚无正式版", "No public release yet")
        case .available: return L10n.text("update.available.title", model.release?.version ?? "")
        case .failed: return L10n.local("更新未完成", "Update unsuccessful")
        case .transfer(.downloading(let progress)): return L10n.text("update.downloading", progress.formatted(.percent.precision(.fractionLength(0))))
        case .transfer(.verifying): return L10n.local("正在验证更新…", "Verifying update…")
        case .transfer(.ready): return L10n.local("准备好重启了", "Ready to restart")
        case .transfer(.blocked), .transfer(.retryQuit): return L10n.local("正在等待退出", "Waiting to quit")
        case .transfer(.cancelling): return L10n.local("正在取消…", "Cancelling…")
        case .transfer(.installing): return L10n.text("update.installing")
        default: return L10n.local("正在检查更新…", "Checking for updates…")
        }
    }
    private var message: String {
        switch model.state {
        case .latest: return L10n.text("update.latest.body", model.runningVersion)
        case .unpublished: return L10n.local("GitHub 上还没有可下载的 Pinfind 正式版。", "There is no stable Pinfind release on GitHub yet.")
        case .failed:
            return model.release == nil
                ? L10n.local("无法获取或确认 GitHub 发布信息。请稍后重试。", "Couldn’t retrieve or validate the release on GitHub. Try again later.")
                : L10n.local("未能下载、验证或安装更新。已保留当前版本。", "The update could not be downloaded, verified or installed. Your version is unchanged.")
        case .transfer(.blocked(let reason)): return explanation(reason)
        case .transfer(.retryQuit): return model.blocker().map(explanation) ?? L10n.local("已安排安装。退出 Pinfind 即可完成更新。", "Installation is scheduled. Quit Pinfind to finish updating.")
        case .transfer(.ready): return L10n.local("更新已验证。确认后 Pinfind 会退出、安装更新并重新打开。", "Update verified. Confirm to quit Pinfind, install the update and reopen.")
        case .transfer(.cancelling): return L10n.local("等待当前步骤安全结束。", "Waiting for the current step to finish safely.")
        case .transfer(.installing): return L10n.local("安装后将重新打开 Pinfind。", "Pinfind will reopen after installation.")
        case .transfer: return L10n.local("安装前会再次请你确认。", "You’ll be asked to confirm before installation.")
        case .available: return L10n.text("update.available.current", model.runningVersion)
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
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                if let icon = FunctionalIcons.art("pinfind") {
                    Image(nsImage: icon).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pinfind").font(.headline)
                    Text(L10n.local("软件更新", "Software Update")).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if case .transfer = model.state {} else {
                    Button(action: model.dismiss) { Image(systemName: "xmark") }
                        .buttonStyle(GlassActionStyle(height: 28, circular: true))
                        .accessibilityLabel(L10n.local("关闭", "Close"))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.weight(.semibold))
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.state == .available, let release = model.release {
                ScrollView {
                    Text(verbatim: release.summary.isEmpty ? L10n.local("请在 GitHub 查看版本说明。", "See GitHub for release notes.") : release.summary)
                        .lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.background(Color(nsColor: Theme.Surface.section), in: RoundedRectangle(cornerRadius: Theme.Surface.sectionRadius))
                Button(L10n.local("完整版本说明 ↗", "Full release notes ↗")) { openURL(release.notes) }.buttonStyle(.link)
            } else if case .transfer(.downloading(let progress)) = model.state {
                ProgressView(value: progress).accessibilityLabel(title)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { controls }.buttonStyle(GlassActionStyle())
        }.padding(24).frame(width: 440, height: model.state == .available ? 406 : 270)
            .background(PanelBackground(snapshot: model.snapshot).allowsHitTesting(false))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Surface.windowRadius, style: .continuous))
    }
    @ViewBuilder private var controls: some View {
        switch model.state {
        case .available:
            Button(L10n.text("update.skip"), action: model.skip).accessibilityIdentifier("update.skip")
            Spacer()
            Button(model.canInstall ? L10n.text("update.install") : L10n.local("下载新版", "Download DMG"), action: model.install)
                .buttonStyle(GlassActionStyle(emphasis: .primary)).accessibilityIdentifier("update.install")
        case .failed:
            Button(model.release == nil ? L10n.text("about.releases") : L10n.local("下载新版", "Download DMG")) {
                openURL(model.release?.download ?? PinfindRelease.releases)
            }
            Spacer()
            Button(L10n.local("重试", "Retry")) { model.check() }.buttonStyle(GlassActionStyle(emphasis: .primary))
        case .transfer(.installing), .transfer(.cancelling):
            ProgressView().controlSize(.small)
        case .transfer(.ready), .transfer(.blocked), .transfer(.retryQuit):
            if model.state != .transfer(.retryQuit) { cancelButton }
            Spacer()
            Button(confirmTitle, action: model.confirm).buttonStyle(GlassActionStyle(emphasis: .primary)).accessibilityIdentifier("update.confirm")
        case .transfer, .checking:
            if case .transfer(.downloading) = model.state {} else { ProgressView().controlSize(.small) }
            Spacer(); cancelButton
        default:
            Spacer()
            Button(L10n.local("关闭", "Close"), action: model.dismiss).buttonStyle(GlassActionStyle(emphasis: .primary))
        }
    }
    private var cancelButton: some View {
        Button(L10n.local("取消", "Cancel"), action: model.cancel).accessibilityIdentifier("update.cancel")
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
