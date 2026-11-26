import AppKit
import Foundation
import SwiftUI
import WorkspaceHubCore

enum WorkspaceViewMode: String, CaseIterable, Hashable {
    case cards = "cards"
    case list = "list"

    var displayName: String {
        switch self {
        case .cards: return "卡片"
        case .list: return "列表"
        }
    }

    var symbolName: String {
        switch self {
        case .cards: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

enum DeliverableKindFilter: String, CaseIterable, Hashable {
    case all = "all"
    case video = "video"
    case document = "document"
    case web = "web"
    case other = "other"

    var displayName: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频"
        case .document: return "文档"
        case .web: return "网页"
        case .other: return "其他"
        }
    }

    var kind: DeliverableKind? {
        switch self {
        case .all: return nil
        case .video: return .video
        case .document: return .document
        case .web: return .web
        case .other: return .other
        }
    }
}

// MARK: - 1. 索引数据层（仅数据变动时更新）

@MainActor
final class IndexCatalogStore: ObservableObject {
    @Published private(set) var workspaces: [WorkspaceRecord] = [] {
        didSet { rebuildWorkspaceIndexes() }
    }
    @Published private(set) var deliverables: [DeliverableArtifact] = [] {
        didSet { rebuildDeliverableIndexes() }
    }
    @Published private(set) var roots: [ScanRoot] = []
    @Published private(set) var exclusionRules: [ExclusionRule] = []
    @Published private(set) var settings: AppSettings = .default
    @Published private(set) var restrictedPaths: [TCCRestrictedPath] = []
    @Published private(set) var topEntriesCache: [String: [WorkspaceTopEntry]] = [:]
    @Published private(set) var directoryLoadErrors: [String: String] = [:]
    @Published private(set) var changeEventsCache: [String: [WorkspaceChangeEvent]] = [:]
    @Published private(set) var loadingTopEntriesPaths: Set<String> = []

    private(set) var workspacesByPath: [String: WorkspaceRecord] = [:]
    private(set) var deliverablesByWorkspace: [String: [DeliverableArtifact]] = [:]

    var trackedCount: Int {
        workspaces.reduce(0) { $0 + ($1.isTracked ? 1 : 0) }
    }

    var unreadTrackedCount: Int {
        workspaces.reduce(0) { $0 + (($1.isTracked && $1.hasUnreadChanges) ? 1 : 0) }
    }

    private func rebuildWorkspaceIndexes() {
        workspacesByPath = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.path, $0) })
    }

    private func rebuildDeliverableIndexes() {
        deliverablesByWorkspace = Dictionary(grouping: deliverables, by: { $0.workspacePath })
    }

    func applyLoadedState(
        roots: [ScanRoot],
        workspaces: [WorkspaceRecord],
        deliverables: [DeliverableArtifact],
        rules: [ExclusionRule],
        settings: AppSettings
    ) {
        self.roots = roots
        self.workspaces = workspaces
        self.deliverables = deliverables
        self.exclusionRules = rules
        self.settings = settings
    }

    func applyScanResult(_ result: ScanResult) {
        // 合并持久化后最新的本地状态已在 ScanResult 构建前注入，这里直接原子替换并清空旧清单缓存
        self.workspaces = result.workspaces
        self.deliverables = result.deliverables
        self.restrictedPaths = result.restrictedPaths
        self.topEntriesCache.removeAll()
        self.directoryLoadErrors.removeAll()
    }

    func setRoots(_ roots: [ScanRoot]) {
        self.roots = roots
    }

    func setExclusionRules(_ rules: [ExclusionRule]) {
        self.exclusionRules = rules
    }

    func setSettings(_ settings: AppSettings) {
        self.settings = settings
    }

    func updateWorkspace(_ updated: WorkspaceRecord) {
        if let idx = workspaces.firstIndex(where: { $0.path == updated.path }) {
            workspaces[idx] = updated
        }
    }

    func mutateWorkspace(path: String, _ transform: (inout WorkspaceRecord) -> Void) {
        guard let idx = workspaces.firstIndex(where: { $0.path == path }) else { return }
        var copy = workspaces[idx]
        transform(&copy)
        workspaces[idx] = copy
    }

    func setLoadingTopEntries(_ loading: Bool, for path: String) {
        if loading {
            loadingTopEntriesPaths.insert(path)
        } else {
            loadingTopEntriesPaths.remove(path)
        }
    }

    func setTopEntries(_ entries: [WorkspaceTopEntry], for path: String) {
        directoryLoadErrors.removeValue(forKey: path)
        topEntriesCache[path] = entries
    }

    func setDirectoryLoadError(_ message: String?, for path: String) {
        if let message {
            directoryLoadErrors[path] = message
        } else {
            directoryLoadErrors.removeValue(forKey: path)
        }
    }

    func setChangeEvents(_ events: [WorkspaceChangeEvent], for path: String) {
        changeEventsCache[path] = events
    }

    func prependChangeEvent(_ event: WorkspaceChangeEvent) {
        var existing = changeEventsCache[event.workspacePath] ?? []
        existing.insert(event, at: 0)
        if existing.count > 30 {
            existing = Array(existing.prefix(30))
        }
        changeEventsCache[event.workspacePath] = existing

        mutateWorkspace(path: event.workspacePath) { ws in
            ws.lastChangeAt = event.detectedAt
            ws.hasUnreadChanges = true
        }
    }
}

// MARK: - 2. 导航与选区层（与扫描进度完全隔离）

@MainActor
final class NavigationSelectionStore: ObservableObject {
    @Published var destination: SidebarDestination = .allWorkspaces
    @Published var viewMode: WorkspaceViewMode = .cards
    @Published var sortOption: WorkspaceSortOption = .modifiedDesc
    @Published var filterCriteria = WorkspaceFilterCriteria()
    @Published var deliverableKindFilter: DeliverableKindFilter = .all
    @Published var searchQuery: String = ""
    @Published var searchFocusTrigger: Int = 0

    @Published var selectedWorkspacePath: String? = nil
    @Published var selectedDeliverablePath: String? = nil

    // 应用内混合浏览状态（主区下钻 + 选中具体文件）
    @Published var browsingWorkspacePath: String? = nil
    @Published var browsingDirectoryPath: String? = nil
    @Published var selectedFileEntryPath: String? = nil

    @Published var isSidebarVisible: Bool = true
    @Published var isInspectorVisible: Bool = true
    @Published var inspectorWidth: CGFloat = 324
    @Published var isCompactWidth: Bool = false

    @Published var isSettingsPresented: Bool = false
    @Published var isFilterPopoverPresented: Bool = false

    @Published var toastMessage: String? = nil
    @Published var zoomHudText: String? = nil

    func handleWindowWidthChange(_ width: CGFloat) {
        let shouldBeCompact = width < 1240
        if shouldBeCompact != isCompactWidth {
            isCompactWidth = shouldBeCompact
            if shouldBeCompact {
                // 宽窗切到窄窗时自动收起详情栏，避免挤压主区域
                isInspectorVisible = false
            }
        }
    }

    func enterWorkspaceBrowser(workspacePath: String, directoryPath: String? = nil) {
        selectedWorkspacePath = workspacePath
        browsingWorkspacePath = workspacePath
        browsingDirectoryPath = directoryPath ?? workspacePath
        selectedFileEntryPath = nil
    }

    func navigateBrowser(to directoryPath: String) {
        browsingDirectoryPath = directoryPath
        selectedFileEntryPath = nil
    }

    func exitWorkspaceBrowser() {
        browsingWorkspacePath = nil
        browsingDirectoryPath = nil
        selectedFileEntryPath = nil
    }
}

// MARK: - 3. 扫描进度层（高频跳动只影响自身订阅者）

@MainActor
final class ScanProgressStore: ObservableObject {
    @Published var snapshot: ScanProgressSnapshot = .idle
    @Published var lastCompletedAt: Date? = nil
    @Published var errorMessage: String? = nil
}

// MARK: - 应用协调器

@MainActor
final class AppCoordinator: ObservableObject {
    let catalog = IndexCatalogStore()
    let navigation = NavigationSelectionStore()
    let scanProgress = ScanProgressStore()

    private let scanner = WorkspaceScanner()
    private let bookmarkManager = BookmarkManager()
    private var store: DatabaseStore?
    private var watcher: FSEventWatcher?
    private var activeScopedURLs: [String: URL] = [:]
    private var keyMonitor: Any?
    private var toastDismissTask: Task<Void, Never>?
    private var zoomDismissTask: Task<Void, Never>?

    init() {
        do {
            self.store = try DatabaseStore()
        } catch {
            self.scanProgress.errorMessage = "数据库初始化失败: \(error.localizedDescription)"
        }

        self.watcher = FSEventWatcher(debounceInterval: 1.5) { [weak self] event in
            Task { @MainActor [weak self] in
                await self?.handleIncomingFSEvent(event)
            }
        }

        installKeyboardMonitor()
        Task {
            await bootstrap()
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        watcher?.stop()
        for (_, url) in activeScopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - 启动与扫描

    func bootstrap() async {
        guard let store else { return }
        do {
            let roots = try await store.loadScanRoots()
            let workspaces = try await store.loadWorkspaces()
            let deliverables = try await store.loadDeliverables()
            let rules = try await store.loadExclusionRules()
            let settings = try await store.loadAppSettings()

            catalog.applyLoadedState(
                roots: roots,
                workspaces: workspaces,
                deliverables: deliverables,
                rules: rules,
                settings: settings
            )

            activateRootBookmarks(roots)
            refreshFileWatcher()

            if let first = workspaces.first, navigation.selectedWorkspacePath == nil {
                navigation.selectedWorkspacePath = first.path
                loadDetailsInBackground(for: first.path)
            }

            if !roots.isEmpty {
                await rescanAll()
            }
        } catch {
            scanProgress.errorMessage = "加载本地索引失败: \(error.localizedDescription)"
        }
    }

    func rescanAll() async {
        guard let store, !scanProgress.snapshot.isScanning else { return }
        scanProgress.errorMessage = nil

        let currentRoots = catalog.roots
        let rules = catalog.exclusionRules
        let settings = catalog.settings
        let existingMap = catalog.workspacesByPath

        scanProgress.snapshot = ScanProgressSnapshot(
            isScanning: true,
            scannedRootCount: 0,
            totalRootCount: currentRoots.filter(\.isEnabled).count,
            discoveredWorkspaceCount: 0,
            currentPath: ""
        )

        let progressStore = self.scanProgress
        let scanner = self.scanner
        let bookmarkManager = self.bookmarkManager

        let outcome = await Task.detached(priority: .userInitiated) {
            bookmarkManager.withAccessibleRoots(currentRoots) { accessibleRoots in
                let result = scanner.scan(
                    roots: accessibleRoots,
                    exclusionRules: rules,
                    skipDefaultCaches: settings.skipDefaultCaches,
                    existingMetadataByPath: existingMap,
                    onProgress: { snapshot in
                        Task { @MainActor in
                            progressStore.snapshot = snapshot
                        }
                    }
                )
                return (accessibleRoots, result)
            }
        }.value

        let refreshedRoots = outcome.0
        let scanResult = outcome.1

        do {
            // 若解析期间刷新了 stale bookmark，回写数据库
            for root in refreshedRoots {
                if let old = currentRoots.first(where: { $0.id == root.id }),
                   (old.bookmarkData != root.bookmarkData || old.bookmarkStale != root.bookmarkStale) {
                    try await store.saveScanRoot(root)
                }
            }
            try await store.saveScanResult(scanResult)

            // 重新从库内读取一次或确保保留了扫描过程中并发编辑的本地工作流字段
            let persistedWorkspaces = try await store.loadWorkspaces()
            let persistedDeliverables = try await store.loadDeliverables()
            let mergedResult = ScanResult(
                effectiveRoots: scanResult.effectiveRoots,
                deduplicatedRootPaths: scanResult.deduplicatedRootPaths,
                workspaces: persistedWorkspaces,
                deliverables: persistedDeliverables,
                restrictedPaths: scanResult.restrictedPaths,
                completedAt: scanResult.completedAt
            )

            catalog.setRoots(refreshedRoots)
            catalog.applyScanResult(mergedResult)
            scanProgress.snapshot = .idle
            scanProgress.lastCompletedAt = scanResult.completedAt

            refreshFileWatcher()

            if case .root(let activeRootPath) = navigation.destination,
               !refreshedRoots.contains(where: { $0.path == activeRootPath && $0.isEnabled }) {
                navigation.destination = .allWorkspaces
            }

            if let selected = navigation.selectedWorkspacePath {
                if catalog.workspacesByPath[selected] == nil {
                    if let fallback = persistedWorkspaces.first?.path {
                        navigation.selectedWorkspacePath = fallback
                        loadDetailsInBackground(for: fallback, forceRefreshEntries: true)
                    } else {
                        navigation.selectedWorkspacePath = nil
                    }
                    if navigation.browsingWorkspacePath == selected {
                        navigation.exitWorkspaceBrowser()
                    }
                } else {
                    loadDetailsInBackground(for: selected, forceRefreshEntries: true)
                    if let browsingDir = navigation.browsingDirectoryPath {
                        loadDirectoryEntries(for: browsingDir, forceRefresh: true)
                    }
                }
            } else if let first = persistedWorkspaces.first {
                navigation.selectedWorkspacePath = first.path
                loadDetailsInBackground(for: first.path, forceRefreshEntries: true)
            }
        } catch {
            scanProgress.snapshot = .idle
            scanProgress.errorMessage = "保存扫描索引失败: \(error.localizedDescription)"
        }
    }

    // MARK: - 选区与后台懒加载

    func selectWorkspace(_ path: String) {
        let changed = navigation.selectedWorkspacePath != path
        navigation.selectedWorkspacePath = path
        navigation.selectedDeliverablePath = nil

        if changed {
            let now = Date()
            let wasUnread = catalog.workspacesByPath[path]?.hasUnreadChanges == true
            catalog.mutateWorkspace(path: path) { ws in
                ws.lastAccessedAt = now
                if wasUnread {
                    ws.hasUnreadChanges = false
                }
            }
            Task.detached(priority: .utility) { [store] in
                try? await store?.recordWorkspaceAccess(path: path, accessedAt: now)
            }
        }

        loadDetailsInBackground(for: path)
    }

    func selectDeliverable(_ artifact: DeliverableArtifact) {
        navigation.selectedDeliverablePath = artifact.path
        if navigation.selectedWorkspacePath != artifact.workspacePath {
            navigation.selectedWorkspacePath = artifact.workspacePath
            loadDetailsInBackground(for: artifact.workspacePath)
        }
    }

    func loadDetailsInBackground(for workspacePath: String, forceRefreshEntries: Bool = false) {
        loadDirectoryEntries(for: workspacePath, forceRefresh: forceRefreshEntries)

        let needsChanges = catalog.changeEventsCache[workspacePath] == nil
        if needsChanges, let store {
            Task { @MainActor [weak self] in
                let events = await Task.detached(priority: .userInitiated) {
                    (try? await store.loadChangeEvents(workspacePath: workspacePath, limit: 30)) ?? []
                }.value
                self?.catalog.setChangeEvents(events, for: workspacePath)
            }
        }
    }

    func loadDirectoryEntries(for directoryPath: String, forceRefresh: Bool = false) {
        let stdPath = URL(fileURLWithPath: directoryPath).standardizedFileURL.path
        let needsEntries = forceRefresh || catalog.topEntriesCache[stdPath] == nil
        guard needsEntries else { return }

        catalog.setLoadingTopEntries(true, for: stdPath)
        catalog.setDirectoryLoadError(nil, for: stdPath)
        let rules = catalog.exclusionRules
        let skipCaches = catalog.settings.skipDefaultCaches
        let currentRoots = catalog.roots
        let scanner = self.scanner
        let bookmarkManager = self.bookmarkManager

        Task { @MainActor [weak self] in
            let result: Result<[WorkspaceTopEntry], Error> = await Task.detached(priority: .userInitiated) {
                bookmarkManager.withAccessibleRoots(currentRoots) { _ in
                    do {
                        let entries = try scanner.listDirectoryEntries(
                            at: stdPath,
                            exclusionRules: rules,
                            skipDefaultCaches: skipCaches
                        )
                        return .success(entries)
                    } catch {
                        return .failure(error)
                    }
                }
            }.value

            guard let self else { return }
            switch result {
            case .success(let entries):
                self.catalog.setTopEntries(entries, for: stdPath)
            case .failure(let error):
                self.catalog.setDirectoryLoadError(error.localizedDescription, for: stdPath)
            }
            self.catalog.setLoadingTopEntries(false, for: stdPath)
        }
    }

    func openWorkspaceInApp(_ workspacePath: String, directoryPath: String? = nil) {
        let targetDir = directoryPath ?? workspacePath
        navigation.enterWorkspaceBrowser(workspacePath: workspacePath, directoryPath: targetDir)
        loadDirectoryEntries(for: targetDir)
    }

    func navigateBrowserUp() {
        guard let wsPath = navigation.browsingWorkspacePath,
              let dirPath = navigation.browsingDirectoryPath else {
            return
        }
        let stdWS = URL(fileURLWithPath: wsPath).standardizedFileURL.path
        let stdDir = URL(fileURLWithPath: dirPath).standardizedFileURL.path
        if stdDir == stdWS {
            navigation.exitWorkspaceBrowser()
            return
        }
        let parent = URL(fileURLWithPath: stdDir).deletingLastPathComponent().standardizedFileURL.path
        if parent.hasPrefix(stdWS) {
            navigation.navigateBrowser(to: parent)
            loadDirectoryEntries(for: parent)
        } else {
            navigation.exitWorkspaceBrowser()
        }
    }

    // MARK: - 工作流编辑与 FSEvents 实时追踪

    func updateWorkflow(
        for path: String,
        alias: String?,
        progressStatus: ProgressStatus,
        note: String?,
        isTracked: Bool
    ) {
        let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normAlias = (trimmedAlias?.isEmpty == true) ? nil : trimmedAlias
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normNote = (trimmedNote?.isEmpty == true) ? nil : trimmedNote

        let previousTracked = catalog.workspacesByPath[path]?.isTracked ?? false
        catalog.mutateWorkspace(path: path) { ws in
            ws.alias = normAlias
            ws.progressStatus = progressStatus
            ws.note = normNote
            ws.isTracked = isTracked
        }

        if previousTracked != isTracked {
            refreshFileWatcher()
        }

        Task.detached(priority: .utility) { [store] in
            try? await store?.updateWorkspaceWorkflow(
                path: path,
                alias: normAlias,
                progressStatus: progressStatus,
                note: normNote,
                isTracked: isTracked
            )
        }
    }

    func toggleTracking(for path: String) {
        guard let ws = catalog.workspacesByPath[path] else { return }
        let nextTracked = !ws.isTracked
        updateWorkflow(
            for: path,
            alias: ws.alias,
            progressStatus: ws.progressStatus,
            note: ws.note,
            isTracked: nextTracked
        )
        showToast(nextTracked ? "已开启追踪: \(ws.displayTitle)" : "已取消追踪: \(ws.displayTitle)")
    }

    func markChangesRead(for path: String) {
        catalog.mutateWorkspace(path: path) { ws in
            ws.hasUnreadChanges = false
        }
        Task.detached(priority: .utility) { [store] in
            try? await store?.markWorkspaceChangesRead(path: path)
        }
    }

    private func handleIncomingFSEvent(_ event: WorkspaceChangeEvent) async {
        guard let ws = catalog.workspacesByPath[event.workspacePath], ws.isTracked else {
            return
        }
        try? await store?.recordWorkspaceChange(event, markUnread: true)
        catalog.prependChangeEvent(event)
        // 若当前工作区停留在前台并已被选中，仍保留本次最近记录并同步刷新顶层清单缓存
        loadDetailsInBackground(for: event.workspacePath, forceRefreshEntries: true)
    }

    private func refreshFileWatcher() {
        let trackedPaths = catalog.workspaces.filter(\.isTracked).map(\.path)
        watcher?.updateWatchedWorkspaces(trackedPaths)
    }

    // MARK: - 根目录与设置管理

    func addRootViaOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "授权并添加"
        panel.message = "选择要只读索引的 AI Agent 工作区根目录"

        presentOpenPanel(panel) { [weak self] url in
            guard let self, let url else { return }
            let stdPath = url.standardizedFileURL.path

            if self.catalog.roots.contains(where: { $0.path == stdPath }) {
                self.showToast("该目录已在扫描列表内")
                return
            }

            guard let store = self.store else {
                self.scanProgress.errorMessage = "本地索引数据库未就绪，无法保存根目录"
                self.showToast("数据库未就绪，无法添加目录")
                return
            }

            let bookmark = try? self.bookmarkManager.createBookmark(for: url)
            let root = ScanRoot(path: stdPath, mode: .subdirectories, bookmarkData: bookmark)

            Task {
                do {
                    try await store.saveScanRoot(root)
                    var updated = self.catalog.roots
                    updated.append(root)
                    self.catalog.setRoots(updated)
                    self.activateRootBookmarks([root])
                    await self.rescanAll()

                    let foundCount = self.catalog.workspaces.filter { $0.rootPath == stdPath }.count
                    if foundCount > 0 {
                        self.showToast("已添加「\(root.displayName)」，发现 \(foundCount) 个工作区")
                    } else {
                        self.showToast("已添加「\(root.displayName)」（暂无工作区，若其本身为空间请切为自身模式）")
                    }
                } catch {
                    self.scanProgress.errorMessage = "保存根目录失败: \(error.localizedDescription)"
                    self.showToast("添加失败: \(error.localizedDescription)")
                }
            }
        }
    }

    func reauthorizeRoot(_ root: ScanRoot) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: root.path)
        panel.prompt = "重新授权"
        panel.message = "请重新选择目录以更新系统访问授权"

        presentOpenPanel(panel) { [weak self] url in
            guard let self, let url else { return }
            guard let store = self.store else {
                self.scanProgress.errorMessage = "本地索引数据库未就绪，无法更新授权"
                self.showToast("数据库未就绪，无法更新授权")
                return
            }

            let bookmark = try? self.bookmarkManager.createBookmark(for: url)
            let updatedRoot = ScanRoot(
                id: root.id,
                path: url.standardizedFileURL.path,
                mode: root.mode,
                bookmarkData: bookmark,
                isEnabled: root.isEnabled,
                addedAt: root.addedAt,
                bookmarkStale: false
            )

            Task {
                do {
                    try await store.saveScanRoot(updatedRoot)
                    var list = self.catalog.roots
                    if let idx = list.firstIndex(where: { $0.id == root.id }) {
                        list[idx] = updatedRoot
                    }
                    self.catalog.setRoots(list)
                    self.activateRootBookmarks([updatedRoot])
                    await self.rescanAll()
                    self.showToast("已更新「\(updatedRoot.displayName)」访问授权")
                } catch {
                    self.scanProgress.errorMessage = "更新授权失败: \(error.localizedDescription)"
                    self.showToast("更新授权失败: \(error.localizedDescription)")
                }
            }
        }
    }

    private func presentOpenPanel(_ panel: NSOpenPanel, completion: @escaping (URL?) -> Void) {
        let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible })
        if let hostWindow {
            panel.beginSheetModal(for: hostWindow) { response in
                completion(response == .OK ? panel.url : nil)
            }
        } else {
            panel.begin { response in
                completion(response == .OK ? panel.url : nil)
            }
        }
    }

    func updateRootMode(_ root: ScanRoot, mode: ScanRootMode) {
        var updated = root
        updated.mode = mode
        saveUpdatedRoot(updated, triggerRescan: true)
    }

    func toggleRootEnabled(_ root: ScanRoot) {
        var updated = root
        updated.isEnabled.toggle()
        saveUpdatedRoot(updated, triggerRescan: true)
    }

    func removeRoot(_ root: ScanRoot) {
        if let scoped = activeScopedURLs.removeValue(forKey: root.path) {
            scoped.stopAccessingSecurityScopedResource()
        }
        var updated = catalog.roots
        updated.removeAll { $0.id == root.id }
        catalog.setRoots(updated)

        Task {
            try? await store?.deleteScanRoot(id: root.id)
            await rescanAll()
        }
    }

    private func saveUpdatedRoot(_ root: ScanRoot, triggerRescan: Bool) {
        var list = catalog.roots
        if let idx = list.firstIndex(where: { $0.id == root.id }) {
            list[idx] = root
        }
        catalog.setRoots(list)
        Task {
            try? await store?.saveScanRoot(root)
            if triggerRescan {
                await rescanAll()
            }
        }
    }

    func addExclusionRule(pattern: String, kind: ExclusionKind) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if catalog.exclusionRules.contains(where: { $0.pattern == trimmed && $0.kind == kind }) {
            showToast("该排除规则已存在")
            return
        }
        var rules = catalog.exclusionRules
        rules.append(ExclusionRule(pattern: trimmed, kind: kind))
        catalog.setExclusionRules(rules)
        Task {
            try? await store?.saveExclusionRules(rules)
            await rescanAll()
        }
    }

    func removeExclusionRule(_ rule: ExclusionRule) {
        var rules = catalog.exclusionRules
        rules.removeAll { $0.id == rule.id }
        catalog.setExclusionRules(rules)
        Task {
            try? await store?.saveExclusionRules(rules)
            await rescanAll()
        }
    }

    func updateSettings(_ transform: (inout AppSettings) -> Void, triggerRescan: Bool = false) {
        var next = catalog.settings
        transform(&next)
        next.uiScale = min(max(next.uiScale, 0.8), 1.4)
        catalog.setSettings(next)
        Task {
            try? await store?.saveAppSettings(next)
            if triggerRescan {
                await rescanAll()
            }
        }
    }

    private func activateRootBookmarks(_ roots: [ScanRoot]) {
        for root in roots where root.isEnabled {
            guard activeScopedURLs[root.path] == nil, let data = root.bookmarkData else { continue }
            if let resolved = try? bookmarkManager.resolveBookmark(data), resolved.isSecurityScoped {
                if resolved.url.startAccessingSecurityScopedResource() {
                    activeScopedURLs[root.path] = resolved.url
                }
            }
        }
    }

    // MARK: - 克制的文件操作

    func openInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func openWithDefaultApp(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func copyPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        showToast("已复制路径")
    }

    func previewWithQuickLook(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if !QuickLookController.shared.togglePreview(url: url) {
            showToast("文件不存在或已被移走")
        }
    }

    func handleCardDoubleClick(_ workspace: WorkspaceRecord) {
        switch catalog.settings.doubleClickBehavior {
        case .openInApp:
            openWorkspaceInApp(workspace.path)
        case .previewFirstDeliverable:
            if let firstDeliverable = catalog.deliverablesByWorkspace[workspace.path]?.first,
               QuickLookController.shared.preview(url: URL(fileURLWithPath: firstDeliverable.path)) {
                return
            }
            openWorkspaceInApp(workspace.path)
        case .openInFinder:
            openInFinder(workspace.path)
        }
    }

    // MARK: - 侧边栏自定义持久化

    func updateSidebarWidth(_ width: CGFloat) {
        let clamped = Double(min(max(width, 190), 340))
        updateSettings { $0.sidebarWidth = clamped }
    }

    func toggleSidebarSectionCollapsed(_ section: SidebarSectionKind) {
        updateSettings { settings in
            if settings.sidebarConfig.collapsedSections.contains(section) {
                settings.sidebarConfig.collapsedSections.remove(section)
            } else {
                settings.sidebarConfig.collapsedSections.insert(section)
            }
        }
    }

    func toggleSidebarSectionHidden(_ section: SidebarSectionKind) {
        updateSettings { settings in
            if settings.sidebarConfig.hiddenSections.contains(section) {
                settings.sidebarConfig.hiddenSections.remove(section)
            } else {
                settings.sidebarConfig.hiddenSections.insert(section)
            }
        }
    }

    func moveSidebarSection(_ section: SidebarSectionKind, offset: Int) {
        updateSettings { settings in
            var order = settings.sidebarConfig.sectionOrder
            guard let idx = order.firstIndex(of: section) else { return }
            let target = idx + offset
            guard target >= 0 && target < order.count else { return }
            order.swapAt(idx, target)
            settings.sidebarConfig.sectionOrder = order
        }
    }

    func toggleSidebarCategoryHidden(_ category: WorkspaceCategory) {
        updateSettings { settings in
            if settings.sidebarConfig.hiddenCategories.contains(category) {
                settings.sidebarConfig.hiddenCategories.remove(category)
            } else {
                settings.sidebarConfig.hiddenCategories.insert(category)
            }
        }
    }

    func toggleSidebarSourceHidden(_ source: AgentSource) {
        updateSettings { settings in
            if settings.sidebarConfig.hiddenSources.contains(source) {
                settings.sidebarConfig.hiddenSources.remove(source)
            } else {
                settings.sidebarConfig.hiddenSources.insert(source)
            }
        }
    }

    func resetSidebarCustomization() {
        updateSettings { settings in
            settings.sidebarWidth = 232
            settings.sidebarConfig = .default
        }
    }

    func openSystemPrivacySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    // MARK: - 缩放与快捷键

    func adjustZoom(delta: Double) {
        let raw = catalog.settings.uiScale + delta
        let rounded = (raw * 10).rounded() / 10
        let clamped = min(max(rounded, 0.8), 1.4)
        updateSettings { $0.uiScale = clamped }
        showZoomHud(scale: clamped)
    }

    func resetZoom() {
        updateSettings { $0.uiScale = 1.0 }
        showZoomHud(scale: 1.0)
    }

    private func showZoomHud(scale: Double) {
        let percent = Int((scale * 100).rounded())
        navigation.zoomHudText = "\(percent)%"
        zoomDismissTask?.cancel()
        zoomDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.navigation.zoomHudText = nil
        }
    }

    func showToast(_ message: String) {
        navigation.toastMessage = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.navigation.toastMessage = nil
        }
    }

    func previewSelectedItemWithSpace() {
        if let fileEntryPath = navigation.selectedFileEntryPath {
            previewWithQuickLook(fileEntryPath)
            return
        }
        if navigation.destination == .deliverables,
           let delivPath = navigation.selectedDeliverablePath {
            previewWithQuickLook(delivPath)
            return
        }
        guard let wsPath = navigation.selectedWorkspacePath else { return }
        if let firstDeliv = catalog.deliverablesByWorkspace[wsPath]?.first {
            previewWithQuickLook(firstDeliv.path)
        } else {
            previewWithQuickLook(wsPath)
        }
    }

    private func installKeyboardMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])

            // 判断当前焦点是否在输入控件中，避免拦截空格键与输入按键
            let responder = NSApp.keyWindow?.firstResponder
            let isTypingInTextField = (responder is NSTextView) || (responder is NSTextField)

            // 空格键预览选中项（无修饰键且不在输入框内）
            if event.keyCode == 49 && flags.isEmpty && !isTypingInTextField && !self.navigation.isSettingsPresented {
                if QuickLookController.shared.isVisible {
                    QuickLookController.shared.close()
                } else {
                    self.previewSelectedItemWithSpace()
                }
                return nil
            }

            // Escape 关闭 Quick Look 预览窗或收起窄窗详情浮层或返回上一级
            if event.keyCode == 53 && flags.isEmpty {
                if QuickLookController.shared.isVisible {
                    QuickLookController.shared.close()
                    return nil
                }
                if !self.navigation.isSettingsPresented && self.navigation.isCompactWidth && self.navigation.isInspectorVisible {
                    withAnimation(HubTheme.quickSpring) {
                        self.navigation.isInspectorVisible = false
                    }
                    return nil
                }
                if !self.navigation.isSettingsPresented && self.navigation.browsingWorkspacePath != nil {
                    self.navigateBrowserUp()
                    return nil
                }
            }

            // 设置弹窗打开时不拦截主窗口全局快捷键
            if self.navigation.isSettingsPresented {
                return event
            }

            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if flags == [.command] && chars == "[" && self.navigation.browsingWorkspacePath != nil {
                self.navigateBrowserUp()
                return nil
            }

            if (flags == [.command] || flags == [.command, .shift]) && (chars == "=" || chars == "+") {
                self.adjustZoom(delta: 0.1)
                return nil
            }

            if flags == [.command] {
                switch chars {
                case "f":
                    self.navigation.searchFocusTrigger += 1
                    return nil
                case "r":
                    Task { await self.rescanAll() }
                    return nil
                case ",":
                    self.navigation.isSettingsPresented = true
                    return nil
                case "-", "_":
                    self.adjustZoom(delta: -0.1)
                    return nil
                case "0":
                    self.resetZoom()
                    return nil
                default:
                    break
                }
            }

            if flags == [.command, .option] {
                switch chars {
                case "s":
                    withAnimation(HubTheme.quickSpring) {
                        self.navigation.isSidebarVisible.toggle()
                    }
                    return nil
                case "i":
                    withAnimation(HubTheme.quickSpring) {
                        self.navigation.isInspectorVisible.toggle()
                    }
                    return nil
                default:
                    break
                }
            }

            if flags == [.command, .shift] && chars == "l" {
                withAnimation(HubTheme.quickSpring) {
                    self.navigation.viewMode = self.navigation.viewMode == .cards ? .list : .cards
                }
                return nil
            }

            return event
        }
    }
}
