import AppKit
import SwiftUI
import Combine
import FoxFindCore
import FoxFindApp

public final class LocalFindExtension: ApplicationExtension {
    let settings: ContentSettings
    private let database: ContentDatabase?
    private var engine: ContentEngine?
    private var provider: ContentSearch?
    private var semanticEngine: SemanticEngine?
    private let semanticModels: SemanticModels
    private weak var catalog: ExternalDriveCatalogReading?
    private var subscription: AnyCancellable?
    private var timer: Timer?
    private var offlineManagers = [String: IndexManager]()
    private var offlineInfo = [String: ExternalDriveInfo]()
    private var previousFolders: [String]
    public var onSearchSourcesChange: (() -> Void)?
    public var onSettingsMenuItemChange: (() -> Void)?
    private var showSettings: (() -> Void)?
    public convenience init() {
        #if DEBUG
        let isolated = ProcessInfo.processInfo.environment["LOCALFIND_TEST_PROFILE"]?.hasPrefix("/") == true
        let args = CommandLine.arguments
        let settingsSnapshot = zip(args, args.dropFirst()).contains { $0 == "--state" && $1 == "settings" }
        if args.contains("--snapshot"), settingsSnapshot || !isolated {
            self.init(snapshotID: UUID().uuidString)
            return
        }
        if isolated {
            self.init(dataDirectory: FileSearchProfile.data, defaults: UserDefaults(suiteName: FileSearchProfile.identifier + ".demo")!)
            return
        }
        #endif
        self.init(dataDirectory: FileSearchProfile.data, defaults: .standard)
    }
    #if DEBUG
    // Settings snapshots must never open user content stores or disclose configured paths.
    init(snapshotID: String) {
        let suite = "FoxFind.snapshot." + snapshotID
        let defaults = UserDefaults(suiteName: suite)!
        defaults.setPersistentDomain(["content.folders": ["/FoxFindDemo/Projects"], "content.labels": false], forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = ContentSettings(defaults: defaults)
        settings = fixture; previousFolders = fixture.folders; database = nil
        semanticModels = SemanticModels(directory: FileManager.default.temporaryDirectory.appendingPathComponent(snapshotID))
    }
    #endif
    init(dataDirectory: URL, defaults: UserDefaults) {
        let settings = ContentSettings(defaults: defaults); self.settings = settings; previousFolders = settings.folders
        semanticModels = SemanticModels(directory: dataDirectory.appendingPathComponent("SemanticModels"))
        let url = dataDirectory.appendingPathComponent("content.sqlite")
        do {
            let db = try ContentDatabase(url: url); database = db
            let budget = BackgroundWorkBudget(monitorMemory: true)
            let engine = ContentEngine(database: db, settings: settings, budget: budget); self.engine = engine
            provider = ContentSearch(database: db, settings: settings, engine: engine)
            DispatchQueue.global(qos: .utility).async {
                if let stats = try? db.statistics() {
                    DispatchQueue.main.async { settings.indexed = stats.indexed; settings.skipped = stats.skipped }
                }
            }
            engine.onResultsChange = { [weak self] in self?.onSearchSourcesChange?() }
            do {
                let semanticDB = try SemanticDatabase(url: dataDirectory.appendingPathComponent("semantic.sqlite"))
                let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/foxfind-semantic-worker")
                let sibling = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("foxfind-semantic-worker")
                let helper = FileManager.default.isExecutableFile(atPath: bundled.path) ? bundled : sibling
                let semantic = SemanticEngine(database: semanticDB, settings: settings, models: semanticModels, helper: helper, budget: budget)
                semanticEngine = semantic; provider?.semantic = SemanticSearch(database: semanticDB, engine: semantic)
                budget.prepareBackground = { [weak search = provider?.semantic] in search?.releaseIdleWorkers() }
                budget.onMemoryPressure = { [weak search = provider?.semantic] in search?.close() }
                semantic.onResultsChange = { [weak self] in self?.onSearchSourcesChange?() }
                semanticModels.onReady = { [weak semantic] in semantic?.request() }
                semantic.refreshStats()
            } catch { settings.semanticError = error.localizedDescription }
        } catch { database = nil; settings.error = error.localizedDescription }
        settings.onChange = { [weak self] in
            guard let self else { return }
            let removed = self.previousFolders.contains { !self.settings.folders.contains($0) }
            self.previousFolders = self.settings.folders
            if removed {
                self.engine?.clear()
                self.semanticEngine?.clear(keeping: self.settings.folders)
            } else {
                self.semanticEngine?.settingsChanged()
            }
            self.engine?.settingsChanged()
            if !self.settings.semanticEnabled || !self.settings.enabled { self.provider?.semantic?.close() }
            self.refreshOffline(); self.onSearchSourcesChange?()
        }
    }
    public var supplementarySearchProvider: SupplementarySearchProvider? { provider }
    public var contentGuideStatus: ContentGuideStatus? {
        ContentGuideStatus(enabled: settings.enabled, paused: settings.paused, running: settings.running,
                           hasError: !settings.error.isEmpty, folders: settings.folders.count, indexed: settings.indexed,
                           completed: settings.completed, total: settings.total, skipped: settings.skipped)
    }
    public var contentGuideUpdates: AnyPublisher<ContentGuideStatus, Never> {
        // Read after @Published has committed; coalesce per-file updates for the guide.
        settings.objectWillChange.receive(on: RunLoop.main).throttle(for: .milliseconds(250), scheduler: RunLoop.main, latest: true)
            .compactMap { [weak self] in self?.contentGuideStatus }.removeDuplicates().eraseToAnyPublisher()
    }
    public func chooseContentFolder(in window: NSWindow) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = settings.text("添加并索引", "Add and index")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.settings.folders = ExcludedFolders.adding([url.resolvingSymlinksInPath().path], to: self.settings.folders)
            self.resumeContentIndexing()
        }
    }
    public func resumeContentIndexing() {
        if !settings.enabled { settings.enabled = true }
        if settings.paused { settings.paused = false }
        engine?.request()
    }
    public func attachExternalDrives(_ catalog: ExternalDriveCatalogReading) {
        self.catalog = catalog
        subscription = catalog.changes.sink { [weak self] in self?.refreshOffline() }
        refreshOffline()
    }
    public func start(chinese: Bool, showSettings: @escaping () -> Void) {
        settings.chinese = chinese; self.showSettings = showSettings
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, self.settings.enabled, !self.settings.paused, !self.settings.folders.isEmpty else { return }
            self.engine?.request()
            if self.settings.semanticEnabled { self.semanticEngine?.request() }
        }
        timer?.tolerance = 10
        refreshOffline()
    }
    public var settingsMenuItem: ApplicationMenuItem? {
        ApplicationMenuItem(title: settings.text("内容搜索设置…", "Content Search…")) { [weak self] in self?.showSettings?() }
    }
    public var isBusyForUpdate: Bool {
        settings.running || settings.semanticRunning || semanticModels.downloading ||
            offlineManagers.values.contains { $0.state == .scanning || $0.isRescanning }
    }
    public func stop() {
        timer?.invalidate(); timer = nil; engine?.stop(); semanticEngine?.stop(); provider?.semantic?.close(); semanticModels.cancel()
        for manager in offlineManagers.values { manager.stop() }
        offlineManagers.removeAll(); subscription = nil
    }
    public func languageDidChange(chinese: Bool) { settings.chinese = chinese; onSettingsMenuItemChange?() }
    public func handle(_ url: URL) {}
    public func searchSources() -> [SearchSource] {
        offlineManagers.keys.sorted().compactMap { id in
            guard let manager = offlineManagers[id], let store = manager.store, let info = offlineInfo[id] else { return nil }
            return SearchSource(id: id, displayName: info.name, isOnline: false, store: store)
        }
    }
    private func refreshOffline() {
        let desired = (catalog?.knownDrives ?? []).filter { settings.offline && $0.enabled && !$0.isConnected }
        let ids = Set(desired.map(\.id))
        for id in Array(offlineManagers.keys) where !ids.contains(id) {
            offlineManagers.removeValue(forKey: id)?.stop(); offlineInfo.removeValue(forKey: id)
        }
        for drive in desired {
            let config = SettingsPreferences.externalIndexConfig(path: drive.path, in: settings.defaults)
            if offlineInfo[drive.id] == drive {
                offlineManagers[drive.id]?.updateConfig(config); continue
            }
            offlineManagers.removeValue(forKey: drive.id)?.stop()
            let manager = IndexManager(config: config, dbURL: drive.catalogURL, volumeUUID: drive.id, settingsDefaults: settings.defaults)
            manager.onIndexChange = { [weak self] in self?.onSearchSourcesChange?() }
            offlineManagers[drive.id] = manager; offlineInfo[drive.id] = drive
            manager.startOffline()
        }
        onSearchSourcesChange?()
    }
    public var offlineDriveSettings: AnyView? { AnyView(OfflineDriveSettings(model: settings)) }
    public func settingsSection(window: @escaping () -> NSWindow?) -> AnyView {
        AnyView(ContentSettingsView(model: settings, semanticModels: semanticModels, rebuildSemantic: { [weak self] in self?.semanticEngine?.clear() }, rebuild: { [weak self] in self?.engine?.clear() }, retry: { [weak self] in self?.engine?.retryIncomplete() }, diagnostics: { [weak self] completion in self?.engine?.loadDiagnostics(completion) }, window: window))
    }
}

private struct OfflineDriveSettings: View {
    @ObservedObject var model: ContentSettings
    var body: some View {
        SettingsGroup {
            Toggle(isOn: $model.offline) {
                SettingsOptionLabel(model.text("拔出磁盘后保留目录搜索", "Search saved catalogs after disconnecting drives"), symbol: "externaldrive.badge.checkmark",
                    note: model.text("连接时先建立目录，正文仅索引所选文件夹。离线结果会标明磁盘，重新连接后可打开。", "Index the drive while connected. Content search covers selected folders. Offline results show the drive name. Reconnect to open files."))
            }
        }
    }
}

private struct ContentSettingsView: View {
    @ObservedObject var model: ContentSettings
    @ObservedObject var semanticModels: SemanticModels
    let rebuildSemantic: () -> Void
    let rebuild: () -> Void
    let retry: () -> Void
    let diagnostics: (@escaping ([ContentIssue]) -> Void) -> Void
    let window: () -> NSWindow?
    @State private var confirmClear = false
    @State private var showIssues = false
    @State private var issues = [ContentIssue]()
    @State private var loadingIssues = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            options
            contentFolders
            indexingDetails.padding(.top, 8)
        }
    }

    private func option(_ title: String, symbol: String, isOn: Binding<Bool>, note: String? = nil, divider: Bool = true) -> some View {
        Toggle(isOn: isOn) {
            SettingsOptionLabel(title, symbol: symbol, note: note)
        }
        .padding(.vertical, 6).frame(minHeight: note == nil ? 48 : 64)
        .overlay(alignment: .top) { if divider { Divider().padding(.leading, 30) } }
    }

    private var options: some View {
        SettingsGroup(model.text("内容搜索", "Content Search"), rows: true) {
            option(model.text("启用内容搜索", "Enable content search"), symbol: "doc.text.magnifyingglass", isOn: $model.enabled,
                   note: model.text("仅索引所选文件夹，文件和索引都保存在这台 Mac 上。", "Only selected folders are indexed. Files and indexes stay on this Mac."), divider: false)
            option(model.text("识别图片和扫描版 PDF 中的文字", "Recognize text in images and scanned PDFs"), symbol: "text.viewfinder", isOn: $model.images)
            option(model.text("识别图片中的场景和物体", "Recognize scenes and objects"), symbol: "photo", isOn: $model.labels,
                   note: model.text("标签以英文为主，常见类别也支持中文。", "Most labels are in English. Common labels also appear in Chinese."))
            option(model.text("搜索文档内容", "Search document contents"), symbol: "doc.text", isOn: $model.documents,
                   note: model.text("支持 PDF、Office、iWork、Markdown、代码等。", "Includes PDF, Office, iWork, Markdown and source code."))
                .help("PDF · Office · Pages/Numbers/Keynote · ODT/ODS/ODP · RTF · TXT/Markdown/Code")
        }
    }

    private var indexStatus: String {
        if model.running { return model.text("正在处理", "Indexing") + " \(model.completed)/\(model.total)" }
        if !model.enabled { return model.text("内容搜索已关闭", "Content search disabled") }
        if model.paused { return model.text("索引已暂停，缓存仍可搜索", "Indexing paused, cache searchable") }
        if model.folders.isEmpty { return model.text("请选择内容文件夹", "Choose content folders") }
        return model.text("等待文件变化", "Watching for changes")
    }

    private var contentFolders: some View {
        SettingsGroup(rows: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(model.text("内容索引文件夹", "Content folders")).fontWeight(.medium)
                    Spacer()
                    Menu(model.text("常用文件夹", "Common Folders")) {
                        ForEach(["Desktop", "Documents", "Downloads", "Pictures"], id: \.self) { name in
                            Button(folderName(name)) {
                                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name)
                                model.folders = ExcludedFolders.adding([url.path], to: model.folders)
                            }
                        }
                    }
                    .menuStyle(.button).fixedSize().frame(minHeight: 28)
                    Button(action: chooseFolder) {
                        Label(model.text("添加文件夹…", "Add Folder…"), systemImage: "plus")
                    }
                }
                .frame(minHeight: 52)
                if model.folders.isEmpty {
                    Text(model.text("尚未选择文件夹，目前只能按文件名查找。", "No folders selected. Filename search is available."))
                        .foregroundStyle(.secondary).font(.system(size: 12)).frame(minHeight: 28)
                }
                ForEach(model.folders, id: \.self) { path in
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 14)).foregroundStyle(.tint).accessibilityHidden(true)
                        Text(path).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                        Spacer(minLength: 0)
                        Button { model.folders.removeAll { $0 == path } } label: {
                            Image(systemName: "minus.circle").font(.system(size: 14)).frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel(model.text("移除 ", "Remove ") + path)
                        .help(model.text("移除文件夹并重建内容缓存", "Remove folder and rebuild content cache"))
                    }
                }
            }
            .padding(.bottom, 8)
            HStack(spacing: 6) {
                let count = model.indexed.formatted()
                Image(systemName: model.running ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                Text(indexStatus + " · " + model.text("已索引 \(count) 项", "\(count) indexed"))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(model.paused ? model.text("继续内容索引", "Resume Indexing") : model.text("暂停内容索引", "Pause Indexing")) { model.paused.toggle() }
                    .fixedSize().disabled(!model.enabled || model.folders.isEmpty)
            }
            .frame(minHeight: 50).overlay(alignment: .top) { Divider() }
        }
    }

    private var indexingDetails: some View {
        SettingsGroup {
            if model.running {
                ProgressView(value: Double(min(model.completed, model.total)), total: Double(max(1, model.total)))
                Text(model.currentFile).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if model.skipped > 0 {
                Text(model.text("\(model.skipped) 项无可用文字、读取失败或达到处理上限。", "\(model.skipped) items have no text, failed extraction, or reached a processing limit."))
                    .font(.footnote).foregroundStyle(.secondary)
                HStack {
                    Button(model.text("查看处理详情…", "View Details…")) {
                        showIssues = true; loadingIssues = true
                        diagnostics { issues = $0; loadingIssues = false }
                    }
                    Button(model.text("重试未完整处理的文件", "Retry Incomplete Files"), action: retry)
                        .disabled(model.paused || !model.enabled)
                }
            }
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).font(.footnote).textSelection(.enabled) }
            Button(model.text("清空内容缓存…", "Clear Content Cache…")) { confirmClear = true }
                .confirmationDialog(model.text("清空后，已启用的文件夹会重新建立索引。原文件不受影响。", "Enabled folders will be reindexed. Original files are unaffected."), isPresented: $confirmClear) {
                    Button(model.text("清空缓存", "Clear Cache"), role: .destructive, action: rebuild)
                }
            Text(model.text("每个文件最多 64 MB、200 万字。PDF 最多 5000 页，其中最多 20 页使用 OCR。跳过未下载的云端文件和已排除的位置。", "Up to 64 MB and 2 million characters per file. PDFs allow 5,000 pages, including up to 20 OCR pages. Undownloaded cloud files and excluded locations are skipped."))
                .font(.caption).foregroundStyle(.secondary)
            SemanticSettingsSection(model: model, models: semanticModels, rebuild: rebuildSemantic, chooseFolder: chooseFolder)
        }
        .sheet(isPresented: $showIssues) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.text("内容索引处理详情", "Content Index Details")).font(.title2).bold()
                    Spacer(); Button(model.text("完成", "Done")) { showIssues = false }
                }
                Text(model.text("最多显示 100 项；达到上限的文件仍保留可用内容。", "Shows up to 100 items. Files at a processing limit retain available content.")).font(.footnote).foregroundStyle(.secondary)
                if loadingIssues { ProgressView() }
                List(issues) { issue in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.path).font(.system(size: 12)).textSelection(.enabled)
                        Text(issue.reason(chinese: model.chinese)).font(.footnote).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
            }.padding(20).frame(width: 680, height: 440)
        }
    }
    private func folderName(_ name: String) -> String {
        model.chinese ? (["Desktop": "桌面", "Documents": "文稿", "Downloads": "下载", "Pictures": "图片"][name] ?? name) : name
    }
    private func chooseFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.prompt = model.text("添加", "Add")
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK { model.folders = ExcludedFolders.adding(panel.urls.map { $0.resolvingSymlinksInPath().path }, to: model.folders) }
        }
        if let window = window() { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}
