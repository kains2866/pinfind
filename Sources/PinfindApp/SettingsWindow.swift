import AppKit
import SwiftUI
import ServiceManagement
import Carbon
import PinfindCore

final class SettingsModel: ObservableObject {
    let appearancePreferences: AppearancePreferences
    let spotlightShortcut: SpotlightShortcut
    @Published private(set) var page: SettingsPage = .general
    private(set) var pages = [SettingsPage]()
    fileprivate func configurePages(hasContent: Bool) {
        pages = SettingsPage.allCases.filter { ($0 != .content || hasContent) && ($0 != .chats || aiTopics != nil) }
        if !pages.contains(page) { page = .general }
    }
    func selectPage(_ destination: SettingsPage, in window: NSWindow?) {
        // Also restore the toolbar's selection when editing or a sheet vetoes a switch.
        defer { window?.toolbar?.selectedItemIdentifier = page.identifier }
        let next = pages.contains(destination) ? destination : .general
        guard next != page, let window, window.attachedSheet == nil else { return }
        // Commit field editors before SwiftUI removes their controls.
        if let responder = window.firstResponder, responder is NSTextView || recording {
            guard window.makeFirstResponder(nil) else { return }
        }
        cancelRecording()
        if next != .content, let guide = (window as? SettingsWindow)?.guide, guide.step == .contentSetup { guide.dismiss() }
        page = next
    }
    @Published private(set) var language: AppLanguage
    @Published var launchAtLogin: Bool
    private var languageObserver: NSObjectProtocol?
    private let languageDefaults: UserDefaults
    private var coverageExplanation: CoverageExplanation?
    let snapshot: Bool
    #if DEBUG
    var previewGlass = false
    #endif
    private let preferences: UserDefaults
    @Published var loginError: String?
    @Published var previewWithSpace: Bool
    @Published var showHomeActivity: Bool
    @Published var excludedExtensionsText: String
    @Published var pinyinEnabled: Bool
    @Published var excludedPaths: [String]
    @Published var keyCode: UInt32
    @Published var modifiers: UInt32
    @Published var indexDependencyDirs: Bool
    @Published var indexPackageContents: Bool
    @Published var indexUserLibrary: Bool
    @Published var indexSystemDirs: Bool
    @Published var recording = false
    @Published var shortcutError: String?
    @Published var coverage = CoverageStats()
    @Published var explanation: String?
    @Published var expandedCoverage: Set<String> = []
    @Published var indexedCount = 0
    @Published var scanDate: Date?
    @Published var granted = false
    @Published var rebuilding = false
    var aiTopics: AITopicManager?
    weak var manager: IndexManager?
    var externalDrives: ExternalDriveCatalogReading?
    private var disconnectedDriveName: String?
    var additionalSources: (() -> [SearchSource])?
    private var inspectionGeneration = 0
    var onConfigChange: (() -> Void)?
    var onPinyinChange: (() -> Void)?
    var suspendHotKey: (() -> Void)?
    var registerHotKey: ((UInt32, UInt32) -> Bool)?
    var onContentChange: (() -> Void)?
    private let snapshotStore: IndexStore?
    private var keyMonitor: Any?
    private var timer: Timer?

    init(snapshotStore: IndexStore? = nil, snapshot: Bool = false, languageDefaults: UserDefaults = .standard,
         preferences: UserDefaults = .standard, spotlightShortcut: SpotlightShortcut? = nil) {
        self.snapshot = snapshot
        self.spotlightShortcut = spotlightShortcut ?? SpotlightShortcut(defaults: preferences, activate: {})
        appearancePreferences = preferences === UserDefaults.standard && !snapshot ? .shared : AppearancePreferences(defaults: preferences)
        self.preferences = preferences
        self.languageDefaults = languageDefaults
        if snapshot, let chinese = L10n.snapshotChinese {
            self.language = chinese ? .chinese : .english
        } else { self.language = L10n.language }
        launchAtLogin = snapshot ? false : SMAppService.mainApp.status == .enabled
        let defaults = preferences
        if !snapshot { SettingsPreferences.register(in: defaults) }
        indexDependencyDirs = snapshot || defaults.bool(forKey: "indexDependencyDirs")
        indexPackageContents = snapshot || defaults.bool(forKey: "indexPackageContents")
        indexUserLibrary = snapshot || defaults.bool(forKey: "indexUserLibrary")
        indexSystemDirs = snapshot || defaults.bool(forKey: "indexSystemDirs")
        previewWithSpace = snapshot ? true : (preferences.object(forKey: "previewWithSpace") as? Bool ?? true)
        showHomeActivity = preferences.object(forKey: "showHomeActivity") as? Bool ?? true
        excludedExtensionsText = snapshot ? "" : (preferences.stringArray(forKey: "excludedExtensions") ?? []).joined(separator: " ")
        pinyinEnabled = snapshot ? true : defaults.bool(forKey: "pinyinEnabled")
        excludedPaths = snapshot ? [] : ExcludedFolders.adding(defaults.stringArray(forKey: "userExcludedPaths") ?? [], to: [])
        keyCode = snapshot ? Shortcut.defaultKeyCode : UInt32(clamping: defaults.integer(forKey: "hotKeyCode"))
        modifiers = snapshot ? Shortcut.defaultModifiers : UInt32(clamping: defaults.integer(forKey: "hotKeyModifiers"))
        self.snapshotStore = snapshotStore
        languageObserver = NotificationCenter.default.addObserver(forName: L10n.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.language = L10n.language
            self.shortcutError = L10n.relocalized(self.shortcutError)
            if let name = self.disconnectedDriveName { self.explanation = L10n.text("explain.disconnectedDrive", name) }
            else if let answer = self.coverageExplanation { self.explanation = L10n.explanation(answer) }
            self.onContentChange?()
        }
        refresh()
    }
    // The form scrolls inside the same fixed viewport used by SettingsShell.
    let contentHeight: CGFloat = 628
    func startRefreshing() {
        refresh(); timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func stopRefreshing() { timer?.invalidate(); timer = nil; cancelRecording() }
    func refresh() {
        spotlightShortcut.refresh()
        let wasGranted = granted
        let login = !snapshot && SMAppService.mainApp.status == .enabled
        if launchAtLogin != login { launchAtLogin = login }
        let access = snapshot ? false : Permissions.hasFullDiskAccess()
        if granted != access { granted = access }
        let scanning = manager?.isRescanning == true || manager?.state == .scanning || manager?.state == .loading
        if rebuilding != scanning { rebuilding = scanning }
        var stats = CoverageStats()
        if let store = snapshotStore ?? manager?.store {
            let values = store.read { (store.liveCount, store.scanFinishedAt, store.coverage) }
            stats = values.2
            if indexedCount != values.0 { indexedCount = values.0 }
            let date = values.1 == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(values.1))
            if scanDate != date { scanDate = date }
        } else { if indexedCount != 0 { indexedCount = 0 }; if scanDate != nil { scanDate = nil } }
        for source in additionalSources?() ?? [] {
            var excludedTypes = CoverageStats()
            excludedTypes.buckets[.fileType] = source.store.read { source.store.coverage[.fileType] }
            stats.merge(excludedTypes)
        }
        if !snapshot { stats.refreshVolumes(excluding: Set((additionalSources?() ?? []).filter(\.isOnline).map { $0.store.rootPath })) }
        if coverage != stats { coverage = stats }
        if wasGranted != granted { onContentChange?() }
    }
    func checkFile(in window: NSWindow?) {
        guard let window else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let path = panel.url?.path else { return }
            self.check(path: path)
        }
    }
    func check(path: String) {
        // Capture extension state on the main thread before inspecting the filesystem.
        let allSources = additionalSources?() ?? []
        let sources = allSources, manager = manager
        let disconnected = externalDrives?.knownDrives.first { drive in
            !drive.isConnected && !allSources.contains { $0.id == drive.id }
                && (path == drive.path || path.hasPrefix(drive.path + "/"))
        }
        inspectionGeneration += 1
        let generation = inspectionGeneration
        DispatchQueue.global(qos: .utility).async {
            let answer = sources.lazy.compactMap { $0.explain(path: path) }.first ?? manager?.explain(path: path) ?? .pending
            DispatchQueue.main.async {
                guard generation == self.inspectionGeneration else { return }
                self.disconnectedDriveName = disconnected?.name
                self.coverageExplanation = answer
                self.explanation = disconnected.map { L10n.text("explain.disconnectedDrive", $0.name) } ?? L10n.explanation(answer)
            }
        }
    }
    func setLogin(_ enabled: Bool) {
        guard !snapshot else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        onContentChange?()
    }
    func setPreviewWithSpace(_ enabled: Bool) {
        previewWithSpace = enabled
        preferences.set(enabled, forKey: "previewWithSpace")
    }
    func setShowHomeActivity(_ enabled: Bool) {
        showHomeActivity = enabled
        preferences.set(enabled, forKey: "showHomeActivity")
        NotificationCenter.default.post(name: SettingsPreferences.homeActivityChanged, object: preferences)
    }
    func historyEnabled(_ option: HistoryOption) -> Bool { option.enabled(in: preferences) }
    func setHistoryOption(_ option: HistoryOption, _ enabled: Bool) {
        guard historyEnabled(option) != enabled else { return }
        objectWillChange.send()
        preferences.set(enabled, forKey: option.rawValue)
        switch option {
        case .recordSearchHistory, .recordRecentFiles:
            NotificationCenter.default.post(name: HistoryOption.recordingChanged, object: preferences, userInfo: ["option": option])
        case .showHomeSearches, .showHomeFavorites, .showHomeRecentFiles:
            NotificationCenter.default.post(name: SettingsPreferences.homeActivityChanged, object: preferences)
        }
    }
    func clearAllHistory() {
        HistoryOption.clearAll(in: preferences)
    }
    var hasPendingExcludedExtensions: Bool {
        excludedExtensionsText != (preferences.stringArray(forKey: "excludedExtensions") ?? []).joined(separator: " ")
    }
    var hasPendingChanges: Bool {
        recording || hasPendingExcludedExtensions
    }
    func commitExcludedExtensions() {
        excludedExtensionsText = SettingsPreferences.setExcludedExtensions(excludedExtensionsText, in: preferences)
    }
    func setPinyin(_ enabled: Bool) {
        pinyinEnabled = enabled; preferences.set(enabled, forKey: "pinyinEnabled")
        onPinyinChange?()
    }
    func setLanguage(_ value: AppLanguage) { L10n.setLanguage(value, in: languageDefaults) }
    func setScope(_ key: String, _ enabled: Bool) {
        switch key {
        case "indexDependencyDirs": indexDependencyDirs = enabled
        case "indexPackageContents": indexPackageContents = enabled
        case "indexUserLibrary": indexUserLibrary = enabled
        case "indexSystemDirs": indexSystemDirs = enabled
        default: preconditionFailure("Unknown scope key")
        }
        preferences.set(enabled, forKey: key)
        onConfigChange?(); refresh()
    }
    func addFolders(in window: NSWindow?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.setExcluded(ExcludedFolders.adding(panel.urls.map(\.path), to: self.excludedPaths))
        }
    }
    func removeFolder(_ path: String) { setExcluded(excludedPaths.filter { $0 != path }) }
    private func setExcluded(_ paths: [String]) {
        guard paths != excludedPaths else { return }
        excludedPaths = paths; preferences.set(paths, forKey: "userExcludedPaths")
        onConfigChange?(); onContentChange?()
    }
    func rebuild() { manager?.rescan(); rebuilding = manager != nil }
    func beginRecording(in window: NSWindow?) {
        guard !recording, let window else { return }
        shortcutError = nil; recording = true; suspendHotKey?(); onContentChange?()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            guard let self, self.recording, let window, event.window === window else { return event }
            self.record(event); return nil
        }
    }
    private func endRecording() {
        recording = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        onContentChange?()
    }
    func cancelRecording() {
        guard recording else { return }
        shortcutError = registerHotKey?(keyCode, modifiers) == true ? nil : L10n.text("settings.shortcutConflict")
        endRecording()
    }
    private func record(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { cancelRecording(); return }
        let reset = event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete)
        let code = reset ? Shortcut.defaultKeyCode : UInt32(event.keyCode)
        let mask = reset ? Shortcut.defaultModifiers : HotKey.carbonModifiers(event.modifierFlags)
        if spotlightShortcut.enabled && SpotlightShortcut.matches(code, mask) {
            shortcutError = L10n.text("settings.spotlightReserved"); onContentChange?(); return
        }
        guard mask & UInt32(cmdKey | controlKey | optionKey) != 0 else {
            shortcutError = L10n.text("settings.shortcutModifier"); onContentChange?(); return
        }
        if registerHotKey?(code, mask) == true {
            keyCode = code; modifiers = mask
            preferences.set(Int(code), forKey: "hotKeyCode")
            preferences.set(Int(mask), forKey: "hotKeyModifiers")
            shortcutError = nil
        } else {
            _ = registerHotKey?(keyCode, modifiers)
            shortcutError = L10n.text("settings.shortcutConflict")
        }
        endRecording()
    }
    deinit {
        timer?.invalidate()
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }
}

private struct SettingsValueControl: ViewModifier {
    @State private var hovered = false
    let symbol: String
    var recording = false
    static func style(_ button: NSButton) {
        button.controlSize = .regular; button.font = .systemFont(ofSize: 13)
        button.bezelStyle = .push; button.isBordered = false
        button.alignment = .center
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Surface.controlRadius, style: .continuous)
        content.frame(width: 164, height: 28)
            .background(Color(nsColor: Theme.Control.secondary), in: shape)
            .background(Color.primary.opacity(hovered ? 0.05 : 0), in: shape)
            .overlay { if recording { shape.strokeBorder(Color.accentColor, lineWidth: 1).allowsHitTesting(false) } }
            .overlay(alignment: .trailing) {
                if !recording {
                    Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                        .padding(.trailing, 12).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onHover { hovered = $0 }
    }
}

private struct LanguagePicker: NSViewRepresentable {
    @ObservedObject var model: SettingsModel
    private final class Popup: NSPopUpButton {
        // The shared background supplies the bezel. Keep AppKit's bezel margins out of the hit area.
        override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    }
    final class Coordinator: NSObject {
        let model: SettingsModel
        init(_ model: SettingsModel) { self.model = model }
        @objc func selected(_ button: NSPopUpButton) {
            guard AppLanguage.allCases.indices.contains(button.indexOfSelectedItem) else { return }
            model.setLanguage(AppLanguage.allCases[button.indexOfSelectedItem])
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = Popup(frame: .zero, pullsDown: false)
        SettingsValueControl.style(button)
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.target = context.coordinator; button.action = #selector(Coordinator.selected(_:))
        button.setAccessibilityIdentifier("settings.language")
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let titles = AppLanguage.allCases.map(\.title)
        if button.itemTitles != titles { button.removeAllItems(); button.addItems(withTitles: titles) }
        button.selectItem(at: AppLanguage.allCases.firstIndex(of: model.language)!)
        button.setAccessibilityLabel(L10n.text("settings.language"))
    }
}

struct AboutSettingsView: View {
    static let repositoryURL = PinfindRelease.repository
    @ObservedObject var updates: UpdateManager
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let icon = FunctionalIcons.art("pinfind") {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Surface.controlRadius))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pinfind").font(.system(size: 16, weight: .semibold))
                    Text("\(updates.runningVersion) · MIT")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.text("update.check")) { updates.check() }.accessibilityIdentifier("settings.checkUpdates")
            }
            Toggle(isOn: $updates.automatic) {
                SettingsOptionLabel(L10n.text("update.auto"), symbol: "arrow.triangle.2.circlepath", note: L10n.text("about.updateHint"))
            }.accessibilityIdentifier("settings.autoUpdates")
            HStack(spacing: 12) {
                Button { openURL(Self.repositoryURL) } label: {
                    Label(L10n.text("about.repository"), systemImage: "arrow.up.right.square")
                }.accessibilityIdentifier("settings.repository")
                Button { openURL(PinfindRelease.releases) } label: {
                    Label(L10n.text("about.releases"), systemImage: "arrow.down.circle")
                }.accessibilityIdentifier("settings.releases")
            }
        }.buttonStyle(SettingsButtonStyle())
    }
}

private struct SettingsForm: View {
    @ObservedObject var model: SettingsModel
    @State private var showingPrivacy = false
    var appExtension: ApplicationExtension?
    var externalDrives: ExternalDriveCatalog
    var window: () -> NSWindow?
    var guideHeader: GuideSettingsHeader?
    var onReplayGuide: (() -> Void)?
    var body: some View {
        ScrollView {
            if model.page == .content { guideHeader }
            VStack(alignment: .leading, spacing: model.page == .general ? Theme.Space.control : Theme.Space.group) {
                switch model.page {
                case .general: general
                case .index: index
                case .scope: scope
                case .content: appExtension?.settingsSection(window: window)
                case .drives:
                    SettingsGroup(L10n.text("drivesTitle")) {
                        ExternalDriveSettings(catalog: externalDrives, chinese: L10n.chinese, window: window)
                    }
                    appExtension?.offlineDriveSettings
                case .chats:
                    if let topics = model.aiTopics { SettingsGroup(L10n.text("topicsTitle")) { AITopicSettings(manager: topics) } }
                case .about: SettingsGroup(L10n.text("about.title")) {
                    AboutSettingsView(updates: model.snapshot ? UpdateManager(snapshot: true) : .shared).id(model.language)
                }
                }
            }
            .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.small)
            .padding(.bottom, model.page == .general ? Theme.Space.group : Theme.Space.page)
            .background(SettingsScrollStyling())
        }
        // Entering the guide on an already scrolled Content page must reveal its first step.
        .id(guideHeader != nil ? "contentSetup" : model.page.rawValue)
        .scrollContentBackground(.hidden).toggleStyle(SettingsToggleStyle()).settingsButtons()
        .frame(width: 540)
    }
    @ViewBuilder private var general: some View {
            AppearanceSettingsView(model: model.appearancePreferences).id(model.language)
            SettingsGroup(rows: true) {
                HStack {
                    SettingsOptionLabel(L10n.text("settings.language"), symbol: "globe"); Spacer()
                    LanguagePicker(model: model).modifier(SettingsValueControl(symbol: "chevron.up.chevron.down"))
                }.settingsRow(first: true, minHeight: 42, verticalPadding: 6)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        SettingsOptionLabel(L10n.text("settings.shortcut"), symbol: "keyboard"); Spacer()
                        ShortcutRecorder(model: model).modifier(SettingsValueControl(symbol: "pencil", recording: model.recording))
                    }
                    if let error = model.shortcutError { hint(error).foregroundStyle(.red) }
                }.settingsRow(minHeight: 42, verticalPadding: 6)
                SpotlightShortcutRow(shortcut: model.spotlightShortcut,
                                     duplicate: SpotlightShortcut.matches(model.keyCode, model.modifiers))
                    .id(model.language).disabled(model.recording).settingsRow(minHeight: 42, verticalPadding: 6)
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(isOn: Binding(get: { model.launchAtLogin }, set: model.setLogin)) {
                        SettingsOptionLabel(L10n.text("settings.login"), symbol: "power")
                    }
                    if let error = model.loginError { hint(error).foregroundStyle(.red) }
                }.settingsRow(minHeight: 42, verticalPadding: 6)
            }
            SettingsGroup(rows: true) {
                Toggle(isOn: Binding(get: { model.pinyinEnabled }, set: model.setPinyin)) {
                    SettingsOptionLabel(L10n.text("settings.pinyin"), symbol: "character.phonetic", note: L10n.text("settings.pinyinHint"))
                }.settingsRow(first: true, minHeight: 42, verticalPadding: 6)
                Toggle(isOn: Binding(get: { model.previewWithSpace }, set: model.setPreviewWithSpace)) {
                    SettingsOptionLabel(L10n.text("settings.previewSpace"), symbol: "eye", note: L10n.text("settings.previewSpaceHint"))
                }.settingsRow(minHeight: 42, verticalPadding: 6)
                Toggle(isOn: Binding(get: { model.showHomeActivity }, set: model.setShowHomeActivity)) {
                    SettingsOptionLabel(L10n.local("首页显示记录与收藏", "History & favorites on home"),
                                        symbol: "clock.arrow.circlepath")
                }
                .toggleStyle(SettingsToggleStyle {
                    Button(L10n.local("隐私与历史记录…", "Privacy & History…")) { showingPrivacy = true }
                        .buttonStyle(SettingsButtonStyle()).fixedSize().padding(.trailing, Theme.Space.control)
                        .accessibilityIdentifier("settings.privacy")
                })
                .help(L10n.local("仅控制首页显示。要停止记录，请打开“隐私与历史记录”。", "This only changes the home screen. To stop recording, open Privacy & History."))
                .accessibilityIdentifier("settings.showHomeActivity")
                .sheet(isPresented: $showingPrivacy) { HistoryPrivacyView(model: model) }
                .settingsRow(minHeight: 42, verticalPadding: 6)
            }
            if let onReplayGuide {
                Button(action: onReplayGuide) { Label(L10n.text("guide.menu"), systemImage: "questionmark.circle") }
            }
    }
    private var index: some View {
            SettingsGroup(L10n.text("settings.index")) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        SettingsOptionLabel(L10n.text("settings.indexed"), symbol: "doc.on.doc"); Spacer()
                        Text(L10n.text("settings.items", Presentation.countText(model.indexedCount)))
                    }
                    if let date = model.scanDate {
                        hint(L10n.text("settings.scanDate", Presentation.dateText(date, now: Date(), calendar: .current, chinese: L10n.chinese)))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if model.coverage.buckets.values.contains(where: { $0.count > 0 }) {
                        Text(L10n.text("coverage.title")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    coverageRow("noAccess", bucket: model.coverage[.noAccess])
                    if model.coverage.scopeCount > 0 {
                        DisclosureGroup(isExpanded: coverageBinding("scope")) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(CoverageReason.allCases.filter { $0.scopeKey != nil && model.coverage[$0].count > 0 }, id: \.self) { reason in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(L10n.text("settings.scope." + reason.scopeKey!) + " · " + String(model.coverage[reason].count))
                                            .font(.footnote).foregroundStyle(.secondary)
                                        examples(model.coverage[reason])
                                    }
                                }
                            }
                            .padding(.top, 4).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                        } label: { Text(L10n.text("coverage.scope", String(model.coverage.scopeCount))).fixedSize(horizontal: false, vertical: true) }
                    }
                    coverageRow("userExcluded", bucket: model.coverage[.userExcluded])
                    coverageRow("fileType", bucket: model.coverage[.fileType])
                    coverageRow("cloud", bucket: model.coverage[.cloud])
                    coverageRow("volumes", bucket: model.coverage[.volumes])
                    Button(L10n.text("coverage.check")) { model.checkFile(in: window()) }
                    if let explanation = model.explanation { hint(explanation) }
                }
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        SettingsOptionLabel(L10n.text("settings.permission"), symbol: "lock.shield"); Spacer()
                        Circle().fill(Color(nsColor: model.granted ? .systemGreen : .systemOrange)).frame(width: 8, height: 8)
                        Text(L10n.text(model.granted ? "settings.granted" : "settings.notGranted"))
                    }
                    if !model.granted { Button(L10n.text("settings.openPermissions"), action: Permissions.openSettings) }
                }
                Button(L10n.text(model.rebuilding ? "settings.rebuilding" : "settings.rebuild"), action: model.rebuild)
                    .disabled(model.rebuilding || model.manager == nil)
            }
    }
    @ViewBuilder private var scope: some View {
            SettingsGroup {
                scopeRow("dependency", symbol: "chevron.left.forwardslash.chevron.right", key: "indexDependencyDirs", enabled: model.indexDependencyDirs)
                scopeRow("packages", symbol: "shippingbox", key: "indexPackageContents", enabled: model.indexPackageContents)
                scopeRow("library", symbol: "books.vertical", key: "indexUserLibrary", enabled: model.indexUserLibrary)
                scopeRow("system", symbol: "gearshape", key: "indexSystemDirs", enabled: model.indexSystemDirs)
            } header: { Text(L10n.text("settings.scope")) }
              footer: { hint(L10n.text("settings.scopeHint")) }
            SettingsGroup {
                HStack {
                    SettingsOptionLabel(L10n.text("settings.excludedTypes"), symbol: "doc.badge.ellipsis")
                    Spacer()
                    ExcludedExtensionsInput(model: model).frame(width: 232, height: 28)
                        .padding(.horizontal, 10)
                        .background(Color(nsColor: Theme.Control.secondary), in: RoundedRectangle(cornerRadius: Theme.Surface.controlRadius))
                        .help(L10n.text("settings.excludedTypesHint"))
                }
                HStack {
                    SettingsOptionLabel(L10n.text("settings.excluded"), symbol: "folder.badge.minus")
                    Spacer()
                    Button(L10n.text("settings.addFolder")) { model.addFolders(in: window()) }
                }
                ForEach(model.excludedPaths, id: \.self) { path in
                    HStack {
                        Text(Presentation.abbreviate(path: path, home: NSHomeDirectory())).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { model.removeFolder(path) } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel(L10n.local("移除 ", "Remove ") + path)
                    }
                }
            } header: { Text(L10n.local("排除项", "Exclusions")) }
              footer: { hint(L10n.local("用空格分隔扩展名。更改排除项会重建索引，排除的文件和文件夹不会出现在搜索结果中。", "Separate extensions with spaces. Changing exclusions rebuilds the index and removes excluded files and folders from results.")) }
    }
    private func coverageBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { model.expandedCoverage.contains(key) }, set: { if $0 { model.expandedCoverage.insert(key) } else { model.expandedCoverage.remove(key) } })
    }
    @ViewBuilder private func coverageRow(_ key: String, bucket: CoverageBucket) -> some View {
        if bucket.count > 0 {
            DisclosureGroup(isExpanded: coverageBinding(key)) { examples(bucket).padding(.top, 4).padding(.leading, 12) }
                label: { Text(L10n.text("coverage." + key, String(bucket.count))).fixedSize(horizontal: false, vertical: true) }
        }
    }
    // Left-aligned, one line each; long paths truncate in the middle and show in full on hover.
    private func examples(_ bucket: CoverageBucket) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(bucket.examples, id: \.self) { path in
                Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func scopeRow(_ name: String, symbol: String, key: String, enabled: Bool) -> some View {
        Toggle(isOn: Binding(get: { enabled }, set: { model.setScope(key, $0) })) {
            SettingsOptionLabel(L10n.text("settings.scope." + name), symbol: symbol, note: L10n.text("settings.scope." + name + "Hint"))
        }
    }
    private func hint(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct ShortcutRecorder: NSViewRepresentable {
    @ObservedObject var model: SettingsModel
    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.onBegin = { [weak model, weak button] in model?.beginRecording(in: button?.window) }
        button.onCancel = { [weak model] in model?.cancelRecording() }
        return button
    }
    func updateNSView(_ button: RecorderButton, context: Context) {
        button.recording = model.recording
        button.title = model.recording ? L10n.text("settings.record") : Shortcut.symbols(keyCode: model.keyCode, modifiers: model.modifiers, space: L10n.text("hint.space"))
        button.setAccessibilityLabel(L10n.text("settings.shortcut"))
        button.setAccessibilityValue(button.title)
        button.contentTintColor = model.recording ? .controlAccentColor : .labelColor
    }
}

private final class RecorderButton: NSButton {
    var recording = false
    var onBegin: (() -> Void)?, onCancel: (() -> Void)?
    init() {
        super.init(frame: .zero)
        SettingsValueControl.style(self)
        setAccessibilityIdentifier("settings.shortcut")
        setButtonType(.momentaryPushIn)
        target = self; action = #selector(begin)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    @objc private func begin() {
        if recording { onCancel?() }
        else if window?.makeFirstResponder(self) == true { onBegin?() }
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 49 || event.keyCode == 36 { begin() } else { super.keyDown(with: event) } }
    override func resignFirstResponder() -> Bool { onCancel?(); return super.resignFirstResponder() }
}

private struct GuidedSettingsContent: View {
    @ObservedObject var guide: GuideModel
    let model: SettingsModel
    let appExtension: ApplicationExtension?
    let externalDrives: ExternalDriveCatalog
    var window: () -> NSWindow?
    var primary: () -> Void
    var returnToSearch: () -> Void
    var replay: () -> Void
    var body: some View {
        SettingsForm(model: model, appExtension: appExtension, externalDrives: externalDrives, window: window,
                     guideHeader: guide.step == .contentSetup ? GuideSettingsHeader(model: guide, primary: primary, returnToSearch: returnToSearch) : nil,
                     onReplayGuide: replay)
    }
}

final class SettingsWindow: NSWindow {
    func insetWindowButtons() {
        guard let close = standardWindowButton(.closeButton) else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowButtonsDidMove(_:)),
            name: NSView.frameDidChangeNotification, object: close)
        alignWindowButtons()
    }
    @objc private func windowButtonsDidMove(_ notification: Notification) {
        // AppKit lays out the buttons one at a time when the title changes.
        DispatchQueue.main.async { [weak self] in self?.alignWindowButtons() }
    }
    private func alignWindowButtons() {
        guard let close = standardWindowButton(.closeButton), close.window === self else { return }
        let center = close.convert(close.bounds, to: nil).midX
        let rtl = windowTitlebarLayoutDirection == .rightToLeft
        let inset = Theme.Space.page - (rtl ? frame.width - center : center)
        guard inset > 0 else { return }
        // Keep AppKit's vertical alignment and spacing, including on older macOS.
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = standardWindowButton(kind) else { continue }
            button.setFrameOrigin(button.frame.offsetBy(dx: rtl ? -inset : inset, dy: 0).origin)
        }
    }
    #if DEBUG
    override func sendEvent(_ event: NSEvent) {
        if settingsModel?.previewGlass == true {
            switch event.type {
            case .appKitDefined, .applicationDefined, .systemDefined: break
            default: return
            }
        }
        super.sendEvent(event)
    }
    #endif
    weak var guide: GuideModel?
    override func keyDown(with event: NSEvent) {
        if dismissGuide(with: event) { return }
        super.keyDown(with: event)
    }
    private func dismissGuide(with event: NSEvent) -> Bool {
        guard event.keyCode == 53, attachedSheet == nil, guide?.step == .contentSetup,
              (firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        guide?.dismiss(); return true
    }
    weak var settingsModel: SettingsModel?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if dismissGuide(with: event) { return true }
        // The accessory app has no Edit menu to dispatch field-editor commands.
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.charactersIgnoringModifiers?.lowercased() == "z", modifiers == .command || modifiers == [.command, .shift],
           let editor = firstResponder as? NSTextView, editor.isFieldEditor, !editor.hasMarkedText() {
            if modifiers.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
            return true
        }
        if modifiers == .command,
           let editor = firstResponder as? NSTextView, editor.isFieldEditor, !editor.hasMarkedText() {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": editor.selectAll(nil); return true
            case "c": editor.copy(nil); return true
            case "x": editor.cut(nil); return true
            case "v": editor.paste(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    let model: SettingsModel
    var onGuidePrimary: (() -> Void)?
    var onGuideReturn: (() -> Void)?
    var onReplayGuide: (() -> Void)?
    var onGuideWindowClose: (() -> Void)?
    init(model: SettingsModel, appExtension: ApplicationExtension? = nil, externalDrives: ExternalDriveCatalog = ExternalDriveCatalog(), guide: GuideModel? = nil) {
        self.model = model
        model.externalDrives = externalDrives
        model.additionalSources = { [weak appExtension, weak externalDrives] in
            (externalDrives?.searchSources() ?? []) + (appExtension?.searchSources() ?? [])
        }
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: model.contentHeight), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.settingsModel = model; window.guide = guide
        model.configurePages(hasContent: appExtension != nil)
        if guide?.step == .contentSetup { model.selectPage(.content, in: window) }
        window.isOpaque = false; window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.title = L10n.text("settings.title"); window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        installNavigation(in: window)
        func host<Content: View>(_ root: Content) {
            let hosting = NSHostingController(rootView: root)
            hosting.safeAreaRegions = .container
            hosting.sizingOptions = []
            window.contentViewController = hosting
        }
        if let guide {
            host(SettingsShell(model: model) { GuidedSettingsContent(guide: guide, model: model,
                appExtension: appExtension, externalDrives: externalDrives, window: { [weak window] in window },
                primary: { [weak self] in self?.onGuidePrimary?() }, returnToSearch: { [weak self] in self?.onGuideReturn?() },
                replay: { [weak self] in self?.onReplayGuide?() }) })
        } else {
            host(SettingsShell(model: model) { SettingsForm(model: model, appExtension: appExtension, externalDrives: externalDrives, window: { [weak window] in window }) })
        }
        model.onContentChange = { [weak self] in self?.resizeToContent() }
        resizeToContent()
        window.insetWindowButtons()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present(page: SettingsPage = .general) {
        guard let window else { return }
        model.selectPage(page, in: window)
        if !window.isVisible { model.startRefreshing(); resizeToContent(); window.center() }
        window.makeKeyAndOrderFront(nil)
    }
    private func resizeToContent() {
        window?.title = L10n.text("settings.title")
        for item in window?.toolbar?.items ?? [] {
            if let page = SettingsPage(rawValue: item.itemIdentifier.rawValue), item.label != page.title { item.label = page.title }
        }
        if let window {
            var frame = window.frame
            frame.origin.y += frame.height - model.contentHeight
            frame.size = NSSize(width: 540, height: model.contentHeight)
            window.setFrame(frame, display: false)
        }
    }
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        (client as? ExcludedExtensionsField)?.editor
    }
    func windowWillClose(_ notification: Notification) {
        if let window, window.firstResponder is NSTextView { _ = window.makeFirstResponder(nil) }
        if !model.snapshot && model.hasPendingExcludedExtensions { model.commitExcludedExtensions() }
        model.stopRefreshing(); onGuideWindowClose?()
    }
    func windowDidResignKey(_ notification: Notification) { model.cancelRecording() }
    func windowDidBecomeKey(_ notification: Notification) { model.refresh() }
}
