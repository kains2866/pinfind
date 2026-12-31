import AppKit
import Carbon
import ServiceManagement
import os
import FoxFindCore

enum AppLog {
    static let logger = Logger(subsystem: FileSearchProfile.identifier, category: "app")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let externalDrives: ExternalDriveCatalog
    private let appExtension: ApplicationExtension?
    private let customSpotlightShortcut: SpotlightShortcut?
    init(appExtension: ApplicationExtension? = nil, externalDrives: ExternalDriveCatalog = ExternalDriveCatalog(),
         spotlightShortcut: SpotlightShortcut? = nil) {
        self.externalDrives = externalDrives
        self.appExtension = appExtension
        self.customSpotlightShortcut = spotlightShortcut
        super.init()
    }
    private let panel = SearchPanel()
    private let aiTopics = AITopicManager()
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var settingsItem: NSMenuItem?, extensionItem: NSMenuItem?
    private var localizedMenuItems: [(String, NSMenuItem)] = []
    private var languageObserver: NSObjectProtocol?
    private var hotKey: HotKey?
    private lazy var spotlightShortcut: SpotlightShortcut = customSpotlightShortcut ?? SpotlightShortcut { [weak self] in
        guard let self else { return }
        if let model = self.settingsController?.model, model.recording {
            model.shortcutError = L10n.text("settings.spotlightReserved")
            return
        }
        self.handleHotKey()
    }
    private var manager: IndexManager?
    private var settingsController: SettingsWindowController?
    private var secondaryInstance = false
    private var openItem: NSMenuItem?, hotKeyFailureItem: NSMenuItem?, spotlightStatusItem: NSMenuItem?
    private var permissionTimer: Timer?
    private var welcomeController: WelcomeWindowController?
    private var welcomeState: WelcomeState?
    private lazy var guide = GuideModel(returningUser: UserDefaults.standard.bool(forKey: "didFinishOnboarding"))
    private var indexStateStartedAt = ProcessInfo.processInfo.systemUptime
    private var limited = false
    private var countItem: NSMenuItem?, limitedItem: NSMenuItem?, loginItem: NSMenuItem?, rescanItem: NSMenuItem?
    static let dbURL = FileSearchProfile.data.appendingPathComponent("index.oilfind")
    private static let showRequest = Notification.Name(FileSearchProfile.identifier + ".show")
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.global(qos: .utility).async { _ = Pinyin.shared }
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            secondaryInstance = true
            DistributedNotificationCenter.default().postNotificationName(Self.showRequest, object: nil, userInfo: nil, deliverImmediately: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
            return
        }
        NSApp.setActivationPolicy(.accessory)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(reopenRequested(_:)), name: Self.showRequest, object: nil)
        let defaults = UserDefaults.standard
        let key = (defaults.object(forKey: "hotKeyCode") as? NSNumber)?.uint32Value ?? Shortcut.defaultKeyCode
        let modifiers = (defaults.object(forKey: "hotKeyModifiers") as? NSNumber)?.uint32Value ?? Shortcut.defaultModifiers
        hotKey = HotKey(keyCode: key, modifiers: modifiers) { [weak self] in self?.handleHotKey() }
        spotlightShortcut.start()
        buildMenu(keyCode: key, modifiers: modifiers)
        UpdateManager.shared.blocker = { [weak self] in self?.updateBlocker }
        UpdateManager.shared.start()
        panel.searchController.supplementaryProvider = appExtension?.supplementarySearchProvider
        panel.searchController.additionalSources = { [weak self] in (self?.externalDrives.searchSources() ?? []) + (self?.appExtension?.searchSources() ?? []) }
        let sourcesChanged: () -> Void = { [weak self] in
            self?.panel.searchController.sourcesChanged()
            self?.settingsController?.model.refresh()
        }
        externalDrives.onSourcesChange = sourcesChanged
        appExtension?.onSearchSourcesChange = sourcesChanged
        appExtension?.attachExternalDrives(externalDrives)
        externalDrives.start()
        panel.searchController.aiTopics = aiTopics; aiTopics.start()
        appExtension?.start(chinese: L10n.chinese, showSettings: { [weak self] in self?.presentSettings(.content) })
        panel.searchController.onSettings = { [weak self] page in self?.presentSettings(page) }
        panel.searchController.guide = guide
        guide.onPrimary = { [weak self] in self?.performGuideAction() }
        guide.observeContent(appExtension)
        if guide.step == .contentSetup { guide.send(.searchContent) }
        if guide.step == .contentSearch { panel.searchController.beginGuidedContentSearch() }
        let fullDiskAccess = Permissions.hasFullDiskAccess()
        var state = WelcomeState(didFinishOnboarding: defaults.bool(forKey: "didFinishOnboarding"), skippedFullDiskAccess: defaults.bool(forKey: "skippedFullDiskAccess"), granted: fullDiskAccess)
        let indexRequest = state.launch()
        welcomeState = state
        AppLog.logger.info("launch hotkeyRegistered=\(self.hotKey != nil, privacy: .public) granted=\(fullDiskAccess, privacy: .public) welcome=\(state.isShowing, privacy: .public)")
        if state.isShowing {
            let controller = WelcomeWindowController(granted: fullDiskAccess)
            welcomeController = controller
            controller.model.onStart = { [weak self] in self?.finishWelcome() }
            controller.model.onSettings = { [weak self] in self?.showSettings() }
            controller.present()
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self else { return }
                let granted = Permissions.hasFullDiskAccess()
                self.welcomeController?.model.granted = granted
                if granted { self.welcomeController?.model.waiting = false }
                if let limited = self.welcomeState?.permissionDetected(granted) { self.startIndex(limited: limited) }
            }
        }
        if let limited = indexRequest { startIndex(limited: limited) }
        if ProcessInfo.processInfo.arguments.contains("--permission-relaunch"), !state.isShowing { panel.show(source: .welcome) }
    }
    private func finishWelcome(source: PanelSource = .welcome) {
        guard welcomeState?.isShowing == true else { return }
        let detected = welcomeState?.permissionDetected(Permissions.hasFullDiskAccess())
        let finished = welcomeState?.finish()
        let request = detected ?? finished
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "didFinishOnboarding")
        defaults.set(welcomeState?.skippedFullDiskAccess == true, forKey: "skippedFullDiskAccess")
        permissionTimer?.invalidate(); permissionTimer = nil
        welcomeController?.finish(); welcomeController = nil
        if let limited = request { startIndex(limited: limited) }
        guide.send(.start); guide.observeContent(appExtension)
        panel.show(source: source)
    }
    private func handleHotKey() {
        spotlightShortcut.refresh()
        if welcomeState?.isShowing == true { finishWelcome(source: .hotkey) }
        else if guide.step == .contentSetup { returnFromGuideSettings(content: guide.content.searchable) }
        else { panel.toggle(source: .hotkey) }
    }

    private func startIndex(limited: Bool) {
        guard manager == nil else { return }
        self.limited = limited
        let manager = IndexManager(config: SettingsPreferences.indexConfig(limited: limited), dbURL: Self.dbURL)
        self.manager = manager; panel.searchController.manager = manager
        settingsController?.model.manager = manager
        panel.searchController.setState(.indexing)
        panel.searchController.searchField.focus()
        indexStateStartedAt = ProcessInfo.processInfo.systemUptime
        manager.onStateChange = { [weak self, weak manager] state in
            guard let self, let manager else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let count = manager.store.map { store in store.read { store.liveCount } } ?? manager.scannedCount
            let name = String(describing: state)
            AppLog.logger.info("index state=\(name, privacy: .public) entries=\(count, privacy: .public) elapsed=\(now - self.indexStateStartedAt, privacy: .public)s")
            self.indexStateStartedAt = now
            self.panel.searchController.managerStateChanged(state)
            if state == .scanning && self.welcomeState?.isShowing != true { self.panel.show(source: .indexing) }
        }
        manager.onIndexChange = { [weak self] in self?.panel.searchController.indexChanged() }
        manager.start()
    }
    private func buildMenu(keyCode: UInt32, modifiers: UInt32) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = FunctionalIcons.image("status-pinfind")!; image.size = NSSize(width: 18, height: 18); image.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.setAccessibilityLabel("Pinfind")
        statusItem?.menu = makeMenu(keyCode: keyCode, modifiers: modifiers, hotKeyAvailable: hotKey != nil)
    }
    private static func menuIcon(_ name: String) -> NSImage? {
        guard let image = FunctionalIcons.image(name)?.copy() as? NSImage else { return nil }
        image.size = NSSize(width: 16, height: 16); image.isTemplate = true; return image
    }
    func makeMenu(keyCode: UInt32 = Shortcut.defaultKeyCode, modifiers: UInt32 = Shortcut.defaultModifiers, hotKeyAvailable: Bool = true) -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false; menu.delegate = self
        statusMenu = menu
        localizedMenuItems.removeAll()
        extensionItem = nil
        func item(_ key: String, _ action: Selector?, _ equivalent: String = "") -> NSMenuItem {
            let value = NSMenuItem(title: L10n.text(key), action: action, keyEquivalent: equivalent)
            let symbols = ["menu.hotkeyFailed": "menu.shield", "menu.spotlightPaused": "menu.shield", "menu.open": "search", "menu.indexing": "menu.index",
                           "menu.limited": "menu.shield", "menu.rescan": "menu.refresh", "menu.loginItem": "menu.login",
                           "menu.settings": "settings", "guide.menu": "menu.guide", "menu.quit": "menu.power", "update.check": "menu.update"]
            value.image = Self.menuIcon(symbols[key]?.replacingOccurrences(of: "menu.", with: "menu-") ?? "settings")
            value.target = self; value.isEnabled = action != nil; menu.addItem(value)
            localizedMenuItems.append((key, value)); return value
        }
        hotKeyFailureItem = item("menu.hotkeyFailed", nil)
        hotKeyFailureItem?.isHidden = hotKeyAvailable
        spotlightStatusItem = item("menu.spotlightPaused", #selector(handleSpotlightMenuAction))
        refreshSpotlightMenuItem()
        openItem = item("menu.open", #selector(showSearch), Shortcut.keyEquivalent(keyCode))
        openItem?.keyEquivalentModifierMask = HotKey.modifierFlags(modifiers)
        menu.addItem(.separator())
        countItem = item("menu.indexing", nil)
        limitedItem = item("menu.limited", #selector(openPermissions))
        rescanItem = item("menu.rescan", #selector(rescan))
        menu.addItem(.separator())
        loginItem = item("menu.loginItem", #selector(toggleLogin))
        loginItem?.view = MenuSwitchRow(title: L10n.text("menu.loginItem"), image: loginItem?.image) { [weak self] in self?.toggleLogin() }
        settingsItem = item("menu.settings", #selector(showSettings), ",")
        refreshExtensionMenu()
        _ = item("guide.menu", #selector(replayGuide))
        _ = item("update.check", #selector(checkUpdates))
        menu.addItem(.separator()); _ = item("menu.quit", #selector(quit), "q")
        appExtension?.onSettingsMenuItemChange = { [weak self] in self?.refreshExtensionMenu() }
        if languageObserver == nil {
            languageObserver = NotificationCenter.default.addObserver(forName: L10n.changed, object: nil, queue: .main) { [weak self] _ in
                self?.appExtension?.languageDidChange(chinese: L10n.chinese)
                self?.localizeMenu()
            }
        }
        return menu
    }
    private func localizeMenu() {
        for (key, item) in localizedMenuItems { item.title = L10n.text(key) }
        if let menu = statusMenu { menuWillOpen(menu) }
    }
    private func registerHotKey(keyCode: UInt32, modifiers: UInt32) -> Bool {
        hotKey?.unregister()
        hotKey = HotKey(keyCode: keyCode, modifiers: modifiers) { [weak self] in self?.handleHotKey() }
        hotKeyFailureItem?.isHidden = hotKey != nil
        if hotKey != nil {
            openItem?.keyEquivalent = Shortcut.keyEquivalent(keyCode)
            openItem?.keyEquivalentModifierMask = HotKey.modifierFlags(modifiers)
        }
        if hotKey != nil { welcomeController?.model.updateShortcut(keyCode, modifiers) }
        return hotKey != nil
    }
    @objc func showSettings() { presentSettings() }
    private func presentSettings(_ page: SettingsPage = .general) {
        panel.hide(source: .settings)
        NSApp.activate(ignoringOtherApps: true)
        if settingsController == nil {
            let model = SettingsModel(spotlightShortcut: spotlightShortcut); model.manager = manager; model.aiTopics = aiTopics
            model.suspendHotKey = { [weak self] in self?.hotKey?.unregister(); self?.hotKey = nil }
            model.registerHotKey = { [weak self] code, mask in self?.registerHotKey(keyCode: code, modifiers: mask) ?? false }
            model.onConfigChange = { [weak self] in
                guard let self else { return }
                self.manager?.updateConfig(SettingsPreferences.indexConfig(limited: self.limited))
                self.externalDrives.scopeChanged()
            }
            model.onPinyinChange = { [weak self] in self?.panel.searchController.startSearch(preserveSelection: true) }
            settingsController = SettingsWindowController(model: model, appExtension: appExtension, externalDrives: externalDrives, guide: guide)
            settingsController?.onGuidePrimary = { [weak self] in self?.performGuideAction() }
            settingsController?.onGuideReturn = { [weak self] in self?.returnFromGuideSettings(content: false) }
            settingsController?.onReplayGuide = { [weak self] in self?.replayGuide() }
            settingsController?.onGuideWindowClose = { [weak self] in
                guard let self, self.guide.step == .contentSetup else { return }
                self.guide.dismiss()
            }
        }
        settingsController?.present(page: page)
    }
    @objc private func replayGuide() {
        if welcomeState?.isShowing == true { finishWelcome() }
        settingsController?.close()
        guide.send(.replay); guide.observeContent(appExtension)
        panel.show(source: .menu)
    }
    private func performGuideAction() {
        switch guide.cardStep {
        case .search: guide.returnToLiveStep(); panel.searchController.searchField.focus()
        case .result: panel.searchController.performGuideResultAction()
        case .contentOffer, .contentSearch:
            guide.send(.configureContent); presentSettings(.content)
        case .contentSetup:
            if guide.content.searchable { returnFromGuideSettings(content: true) }
            else if guide.content.folders > 0 && (!guide.content.enabled || guide.content.paused) { appExtension?.resumeContentIndexing() }
            else if let window = settingsController?.window { appExtension?.chooseContentFolder(in: window) }
        case .success: guide.send(.finish); panel.searchController.searchField.focus()
        default: break
        }
    }
    private func returnFromGuideSettings(content: Bool) {
        if content { guide.send(.searchContent) } else { guide.dismiss() }
        settingsController?.close()
        if content { panel.searchController.beginGuidedContentSearch() }
        else { panel.searchController.toolsBar.mode = .names; panel.searchController.startSearch() }
        panel.show(source: .settings)
    }
    func menuWillOpen(_ menu: NSMenu) {
        defer { MenuIcons.decorate(menu) }
        spotlightShortcut.refresh()
        refreshSpotlightMenuItem()
        refreshExtensionMenu()
        if let store = manager?.store { countItem?.title = L10n.text("menu.indexed", Presentation.countText(store.read { store.liveCount })) }
        else { countItem?.title = L10n.text("menu.indexing") }
        limitedItem?.isHidden = !limited
        rescanItem?.isEnabled = manager?.state == .ready && manager?.isRescanning == false
        refreshLoginSwitch()
    }
    private func refreshSpotlightMenuItem() {
        guard let item = spotlightStatusItem else { return }
        switch spotlightShortcut.state {
        case .needsAccess:
            item.title = L10n.text("menu.spotlightAccess")
            item.isHidden = false
        case .unavailable:
            item.title = L10n.text("menu.spotlightPaused")
            item.isHidden = false
        case .off, .active, .suspended:
            item.isHidden = true
        }
    }
    @objc private func handleSpotlightMenuAction() {
        switch spotlightShortcut.state {
        case .needsAccess:
            presentSettings(.general)
        case .unavailable:
            spotlightShortcut.retry()
            refreshSpotlightMenuItem()
            if spotlightShortcut.state != .active { presentSettings(.general) }
        case .off, .active, .suspended:
            break
        }
    }
    private func refreshExtensionMenu() {
        guard let menu = statusMenu, let settingsItem else { return }
        guard let supplied = appExtension?.settingsMenuItem else {
            if let extensionItem { menu.removeItem(extensionItem) }
            extensionItem = nil
            return
        }
        if extensionItem == nil {
            let item = NSMenuItem(title: supplied.title, action: #selector(performExtensionMenuAction), keyEquivalent: "")
            item.target = self; item.image = Self.menuIcon("face-document")
            menu.insertItem(item, at: menu.index(of: settingsItem) + 1)
            extensionItem = item
        }
        extensionItem?.title = supplied.title
        extensionItem?.isHidden = !supplied.isVisible
    }
    @objc private func performExtensionMenuAction() { appExtension?.settingsMenuItem?.action() }
    @objc private func showSearch() {
        spotlightShortcut.refresh()
        if welcomeState?.isShowing == true { welcomeController?.present() }
        else { panel.show(source: .menu) }
    }
    @objc private func reopenRequested(_ notification: Notification) {
        AppLog.logger.info("reopen requested")
        if welcomeState?.isShowing == true { welcomeController?.present() }
        else { panel.show(source: .reopen) }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reopenRequested(Notification(name: Self.showRequest)); return true
    }
    @objc private func openPermissions() { Permissions.openSettings() }
    @objc private func rescan() { manager?.rescan() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
        refreshLoginSwitch()
    }
    private func refreshLoginSwitch() {
        loginItem?.state = .off
        (loginItem?.view as? MenuSwitchRow)?.update(title: L10n.text("menu.loginItem"), enabled: SMAppService.mainApp.status == .enabled)
    }
    @MainActor @objc private func checkUpdates() { UpdateManager.shared.check() }
    @MainActor private var updateBlocker: UpdateBlocker? {
        if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.attachedSheet != nil }) ||
            settingsController?.model.hasPendingChanges == true || panel.searchController.hasCollectionDraft { return .draft }
        if PendingExports.active || externalDrives.writingPreferences || aiTopics.clearing { return .writing }
        if manager?.state == .scanning || manager?.isRescanning == true || externalDrives.isBuildingCatalog ||
            aiTopics.indexing || appExtension?.isBusyForUpdate == true { return .indexing }
        return nil
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !secondaryInstance else { return .terminateNow }
        guard UpdateManager.shared.permitTermination() else { return .terminateCancel }
        return .terminateNow
    }
    @objc private func quit() { Permissions.cancelRelaunch(); NSApp.terminate(nil) }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { appExtension?.handle(url) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if !secondaryInstance {
            spotlightShortcut.stop()
            UpdateManager.shared.stop(); appExtension?.stop(); aiTopics.stop(); externalDrives.stop()
        }
        settingsController?.model.stopRefreshing(); permissionTimer?.invalidate(); hotKey?.unregister(); manager?.stop()
    }
    deinit { if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) } }
}
