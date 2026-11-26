import Foundation
import SQLite3
import Testing
@testable import WorkspaceHubCore

@Suite("WorkspaceHub 核心引擎测试")
struct WorkspaceHubCoreTests {
    private func makeTempDir(prefix: String = "wh_test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func touchFile(_ url: URL, content: String = "data") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }

    // MARK: - 1. 扫描防重计（嵌套根目录去重、符号链接防死循环、包目录单条目计数、缓存排除）

    @Test("扫描防重计：嵌套根目录外层优先、符号链接不跟随、.app 包按单条目计")
    func scanDeduplicationAndSafetyBoundaries() throws {
        let tempRoot = try makeTempDir(prefix: "scan_dedup")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let outerRoot = tempRoot.appendingPathComponent("outer", isDirectory: true)
        let wsA = outerRoot.appendingPathComponent("projectA", isDirectory: true)
        let innerNestedRoot = wsA.appendingPathComponent("nested", isDirectory: true)

        try touchFile(wsA.appendingPathComponent("main.swift"), content: "print(1)")
        try touchFile(innerNestedRoot.appendingPathComponent("helper.swift"), content: "print(2)")
        // 缓存目录里的文件不应计入
        try touchFile(wsA.appendingPathComponent("node_modules/pkg/index.js"), content: "module")
        // .app 包目录应计为 1 个条目，不展开内部文件
        let bundleDir = wsA.appendingPathComponent("Demo.app/Contents/MacOS", isDirectory: true)
        try touchFile(bundleDir.appendingPathComponent("Demo"), content: "bin")
        try touchFile(wsA.appendingPathComponent("Demo.app/Contents/Info.plist"), content: "plist")

        // 符号链接死循环：指向外层目录，绝不能跟随进入
        let symlinkLoop = wsA.appendingPathComponent("loop_back")
        try FileManager.default.createSymbolicLink(at: symlinkLoop, withDestinationURL: outerRoot)

        let rootOuter = ScanRoot(path: outerRoot.path, mode: .subdirectories)
        let rootInnerSub = ScanRoot(path: wsA.path, mode: .subdirectories)
        let rootInnerSelf = ScanRoot(path: innerNestedRoot.path, mode: .selfDirectory)

        let scanner = WorkspaceScanner()
        let result = scanner.scan(
            roots: [rootInnerSelf, rootOuter, rootInnerSub],
            exclusionRules: [],
            skipDefaultCaches: true
        )

        #expect(result.effectiveRoots.count == 1)
        #expect(result.effectiveRoots.first?.path == outerRoot.standardizedFileURL.path)
        #expect(result.deduplicatedRootPaths.count == 2)
        #expect(result.workspaces.count == 1)

        let ws = try #require(result.workspaces.first)
        // main.swift (1) + helper.swift (1) + Demo.app (1) = 3，不含 node_modules 与符号链接死循环内容
        #expect(ws.fileCount == 3)
        #expect(!ws.topLevelFiles.contains("loop_back"))
    }

    // MARK: - 2. 空时间戳保护

    @Test("空时间戳保护：缺失时间戳绝不回退为 1970 年且 SQLite 保持 NULL")
    func missingTimestampProtection() throws {
        let tempRoot = try makeTempDir(prefix: "null_ts")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        #expect(ScannerTimestampPolicy.sanitize(nil) == nil)
        #expect(ScannerTimestampPolicy.latestDate(directoryDate: nil, fileDates: [nil, nil]) == nil)

        let dbURL = tempRoot.appendingPathComponent("index.sqlite")
        let store = try DatabaseStore(databaseURL: dbURL)

        let ws = WorkspaceRecord(
            path: tempRoot.appendingPathComponent("ws_nil_ts").path,
            name: "ws_nil_ts",
            rootPath: tempRoot.path,
            agentSource: .codex,
            category: .empty,
            fileCount: 0,
            deliverableCount: 0,
            topLevelFiles: [],
            createdAt: nil,
            modifiedAt: nil
        )
        let scanResult = ScanResult(
            effectiveRoots: [ScanRoot(path: tempRoot.path, mode: .subdirectories)],
            deduplicatedRootPaths: [],
            workspaces: [ws],
            deliverables: [],
            restrictedPaths: []
        )
        try store.saveScanResultSync(scanResult)

        let reloaded = try store.loadWorkspacesSync()
        let loadedWS = try #require(reloaded.first)
        #expect(loadedWS.createdAt == nil)
        #expect(loadedWS.modifiedAt == nil)
        #expect(loadedWS.lastAccessedAt == nil)
        #expect(loadedWS.lastChangeAt == nil)
    }

    // MARK: - 3. 并发写库（WAL 模式与多线程并发写入安全）

    @Test("并发写库：WAL 模式启用且并发读写不崩溃不丢数据")
    func concurrentDatabaseWrites() async throws {
        let tempRoot = try makeTempDir(prefix: "wal_concurrency")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("index.sqlite")
        let store = try DatabaseStore(databaseURL: dbURL)

        let mode = try store.currentJournalMode().lowercased()
        #expect(mode == "wal")

        // 先写入 20 个工作区
        var records: [WorkspaceRecord] = []
        for idx in 0..<20 {
            records.append(WorkspaceRecord(
                path: tempRoot.appendingPathComponent("ws_\(idx)").path,
                name: "ws_\(idx)",
                rootPath: tempRoot.path,
                agentSource: .other,
                category: .code,
                fileCount: idx + 1,
                deliverableCount: 0,
                topLevelFiles: ["file.swift"],
                createdAt: Date(),
                modifiedAt: Date()
            ))
        }
        try await store.saveScanResult(ScanResult(
            effectiveRoots: [ScanRoot(path: tempRoot.path, mode: .subdirectories)],
            deduplicatedRootPaths: [],
            workspaces: records,
            deliverables: [],
            restrictedPaths: []
        ))

        // 并发更新工作流元数据与写入访问记录
        try await withThrowingTaskGroup(of: Void.self) { group in
            for idx in 0..<20 {
                let targetPath = records[idx].path
                group.addTask {
                    try await store.updateWorkspaceWorkflow(
                        path: targetPath,
                        alias: "别名_\(idx)",
                        progressStatus: .inProgress,
                        note: "并发测试备注 \(idx)",
                        isTracked: idx % 2 == 0
                    )
                }
                group.addTask {
                    try await store.recordWorkspaceAccess(path: targetPath)
                }
                group.addTask {
                    _ = try await store.loadWorkspaces()
                }
            }
            try await group.waitForAll()
        }

        let loaded = try await store.loadWorkspaces()
        #expect(loaded.count == 20)
        for idx in 0..<20 {
            let match = try #require(loaded.first(where: { $0.name == "ws_\(idx)" }))
            #expect(match.alias == "别名_\(idx)")
            #expect(match.progressStatus == .inProgress)
            #expect(match.isTracked == (idx % 2 == 0))
            #expect(match.lastAccessedAt != nil)
        }
    }

    // MARK: - 4. Bookmark 授权与 TCC 权限受限收集

    @Test("Bookmark 授权：创建解析 Bookmark 有效，且无权限目录被安全收集不崩溃")
    func bookmarkAndTCCRestrictionHandling() throws {
        let tempRoot = try makeTempDir(prefix: "bookmark_tcc")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let authorizedDir = tempRoot.appendingPathComponent("authorized", isDirectory: true)
        try FileManager.default.createDirectory(at: authorizedDir, withIntermediateDirectories: true)

        let manager = BookmarkManager()
        let bookmarkData = try manager.createBookmark(for: authorizedDir)
        let resolved = try manager.resolveBookmark(bookmarkData)
        #expect(resolved.url.standardizedFileURL.path == authorizedDir.standardizedFileURL.path)

        let root = ScanRoot(path: authorizedDir.path, mode: .subdirectories, bookmarkData: bookmarkData)
        let accessedPath = manager.withAccessibleRoots([root]) { resolvedRoots in
            resolvedRoots.first?.path
        }
        #expect(accessedPath == authorizedDir.standardizedFileURL.path)

        // 若非 root 用户，测试 chmod 000 模拟目录权限拒绝被 TCC 收集器捕获
        if getuid() != 0 {
            let deniedDir = tempRoot.appendingPathComponent("denied", isDirectory: true)
            try FileManager.default.createDirectory(at: deniedDir, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: deniedDir.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: deniedDir.path)
            }

            let scanner = WorkspaceScanner()
            let scanResult = scanner.scan(
                roots: [ScanRoot(path: deniedDir.path, mode: .subdirectories)],
                exclusionRules: [],
                skipDefaultCaches: true
            )
            #expect(scanResult.restrictedPaths.contains(where: { $0.path == deniedDir.standardizedFileURL.path }))
        }
    }

    // MARK: - 5. 追踪持久化（钉住追踪、别名、状态、备注、未读蓝点及重扫保留）

    @Test("追踪持久化：重启数据库与重新扫描后均保留本地追踪与工作流元数据")
    func trackingAndMetadataPersistenceAcrossRescan() throws {
        let tempRoot = try makeTempDir(prefix: "tracking_persist")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wsDir = tempRoot.appendingPathComponent("codex-demo", isDirectory: true)
        try touchFile(wsDir.appendingPathComponent("AGENTS.md"), content: "# Agent")
        try touchFile(wsDir.appendingPathComponent("report.pdf"), content: "pdf")

        let dbURL = tempRoot.appendingPathComponent("index.sqlite")
        let scanner = WorkspaceScanner()
        let root = ScanRoot(path: tempRoot.path, mode: .subdirectories)

        // 第一次扫描与设置本地追踪状态
        do {
            let store = try DatabaseStore(databaseURL: dbURL)
            let scan1 = scanner.scan(roots: [root], exclusionRules: [], skipDefaultCaches: true)
            try store.saveScanResultSync(scan1)

            try store.updateWorkspaceWorkflowSync(
                path: wsDir.path,
                alias: "客户交付演示",
                progressStatus: .pendingReview,
                note: "等周五确认",
                isTracked: true
            )
            try store.recordWorkspaceChangeSync(
                WorkspaceChangeEvent(
                    workspacePath: wsDir.path,
                    summary: "report.pdf 发生变动",
                    changedPaths: [wsDir.appendingPathComponent("report.pdf").path]
                ),
                markUnread: true
            )
        }

        // 重新打开数据库并执行第二次扫描，验证本地工作流字段不被覆盖
        do {
            let reopenedStore = try DatabaseStore(databaseURL: dbURL)
            let scan2 = scanner.scan(roots: [root], exclusionRules: [], skipDefaultCaches: true)
            try reopenedStore.saveScanResultSync(scan2)

            let list = try reopenedStore.loadWorkspacesSync()
            let ws = try #require(list.first)
            #expect(ws.agentSource == .codex)
            #expect(ws.alias == "客户交付演示")
            #expect(ws.progressStatus == .pendingReview)
            #expect(ws.note == "等周五确认")
            #expect(ws.isTracked == true)
            #expect(ws.hasUnreadChanges == true)

            let events = try reopenedStore.loadChangeEventsSync(workspacePath: wsDir.path)
            #expect(events.count == 1)
            #expect(events.first?.summary == "report.pdf 发生变动")

            try reopenedStore.markWorkspaceChangesReadSync(path: wsDir.path)
            let afterRead = try #require(try reopenedStore.loadWorkspacesSync().first)
            #expect(afterRead.hasUnreadChanges == false)
        }
    }

    // MARK: - 6. FSEvents 噪音过滤与防抖合并

    @Test("FSEvents 噪音过滤：过滤系统垃圾与临时文件并防抖合并")
    func fsEventsNoiseFilteringAndDebouncing() async throws {
        let noisyPaths = [
            "/tmp/ws/.DS_Store",
            "/tmp/ws/sub/.localized",
            "/tmp/ws/~$proposal.docx",
            "/tmp/ws/draft.tmp",
            "/tmp/ws/.script.swp",
            "/tmp/ws/.git/index.lock",
            "/tmp/ws/node_modules/lodash/index.js",
            "/tmp/ws/._icon.png"
        ]
        for path in noisyPaths {
            #expect(FSEventNoiseFilter.isNoise(path: path), "应当过滤噪音路径: \(path)")
        }

        let validPaths = [
            "/tmp/ws/final_report.pdf",
            "/tmp/ws/slides/deck.pptx",
            "/tmp/ws/src/main.swift"
        ]
        #expect(FSEventNoiseFilter.filterNoise(paths: noisyPaths + validPaths) == validPaths)

        let collector = EventCollector()
        let debouncer = FSEventDebouncer(debounceInterval: 0.15) { event in
            collector.append(event)
        }

        let tracked = ["/tmp/ws"]
        debouncer.receive(changedPaths: ["/tmp/ws/.DS_Store", "/tmp/ws/a.pdf"], trackedWorkspaces: tracked)
        debouncer.receive(changedPaths: ["/tmp/ws/b.mp4", "/tmp/ws/a.pdf"], trackedWorkspaces: tracked)

        try await Task.sleep(nanoseconds: 400_000_000)
        let emitted = collector.snapshot()
        #expect(emitted.count == 1)
        #expect(emitted.first?.changedPaths.count == 2)
    }

    // MARK: - 7. 成品去重与来源/分类准确率

    @Test("成品去重：排除缓存隐藏文件、按路径去重，并正确识别来源与 60% 分类阈值")
    func deliverableDeduplicationAndClassification() throws {
        let tempRoot = try makeTempDir(prefix: "deliverable_dedup")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wsVideo = tempRoot.appendingPathComponent("workbuddy-video", isDirectory: true)
        try touchFile(wsVideo.appendingPathComponent(".workbuddy"), content: "{}")
        try touchFile(wsVideo.appendingPathComponent("cut1.mp4"), content: "v1")
        try touchFile(wsVideo.appendingPathComponent("cut2.mov"), content: "v2")
        try touchFile(wsVideo.appendingPathComponent("final.mp4"), content: "v3")
        try touchFile(wsVideo.appendingPathComponent("notes.md"), content: "notes")
        // 隐藏成品与构建缓存内 HTML 不计入
        try touchFile(wsVideo.appendingPathComponent(".hidden.pdf"), content: "hidden")
        try touchFile(wsVideo.appendingPathComponent("dist/index.html"), content: "dist")

        let root = ScanRoot(path: tempRoot.path, mode: .subdirectories)
        let scanner = WorkspaceScanner()
        let result = scanner.scan(roots: [root], exclusionRules: [], skipDefaultCaches: true)

        let ws = try #require(result.workspaces.first)
        #expect(ws.agentSource == .workBuddy)
        // 3 个视频 / 4 个可见文件 = 75% >= 60% -> 视频
        #expect(ws.category == .video)
        #expect(ws.deliverableCount == 3)

        // 手动构造重复路径列表验证去重器
        let dupList = result.deliverables + result.deliverables
        let deduped = DeliverableDetector.deduplicate(dupList)
        #expect(deduped.count == 3)
        #expect(deduped.allSatisfy { $0.kind == .video })
    }

    // MARK: - 8. 搜索、筛选、排序与时间线分组引擎

    @Test("查询筛选排序引擎：多字段搜索、多条件筛选、空时间排序及时间线分组")
    func queryEngineSearchFilterSortAndTimeline() throws {
        let now = Date()
        let yesterday = now.addingTimeInterval(-24 * 3600)

        let ws1 = WorkspaceRecord(
            path: "/tmp/roots/alpha-demo",
            name: "alpha-demo",
            rootPath: "/tmp/roots",
            agentSource: .codex,
            category: .code,
            fileCount: 12,
            deliverableCount: 2,
            topLevelFiles: ["Package.swift", "final_deck.pptx"],
            createdAt: yesterday,
            modifiedAt: now,
            alias: "客户汇报",
            progressStatus: .pendingReview,
            note: "等周五确认",
            isTracked: true,
            hasUnreadChanges: true
        )
        let ws2 = WorkspaceRecord(
            path: "/tmp/roots/beta-empty",
            name: "beta-empty",
            rootPath: "/tmp/roots",
            agentSource: .qoder,
            category: .empty,
            fileCount: 0,
            deliverableCount: 0,
            topLevelFiles: [],
            createdAt: nil,
            modifiedAt: nil
        )

        // 搜索支持别名、备注、顶层文件名与来源名称
        #expect(WorkspaceQueryEngine.matchesSearch(ws1, query: "客户汇报"))
        #expect(WorkspaceQueryEngine.matchesSearch(ws1, query: "周五"))
        #expect(WorkspaceQueryEngine.matchesSearch(ws1, query: "final_deck.pptx"))
        #expect(WorkspaceQueryEngine.matchesSearch(ws1, query: "codex"))
        #expect(!WorkspaceQueryEngine.matchesSearch(ws2, query: "客户汇报"))

        var filter = WorkspaceFilterCriteria()
        filter.onlyTracked = true
        filter.onlyWithDeliverables = true
        let filtered = WorkspaceQueryEngine.filterAndSort(
            workspaces: [ws2, ws1],
            destination: .allWorkspaces,
            searchQuery: "",
            filter: filter,
            sort: .modifiedDesc,
            now: now
        )
        #expect(filtered.count == 1)
        #expect(filtered.first?.path == ws1.path)

        let sections = WorkspaceQueryEngine.groupByTimeline(
            workspaces: [ws1, ws2],
            sort: .modifiedDesc,
            now: now
        )
        #expect(sections.count == 2)
        #expect(sections.first?.bucket == .today)
        #expect(sections.last?.bucket == .unknownDate)

        // 按根目录筛选
        let rootFiltered = WorkspaceQueryEngine.filterAndSort(
            workspaces: [ws1, ws2],
            destination: .root("/tmp/roots"),
            searchQuery: "",
            filter: WorkspaceFilterCriteria(),
            sort: .nameAsc,
            now: now
        )
        #expect(rootFiltered.count == 2)
    }

    // MARK: - 9. 回归测试：.ts 归类、根目录清理与主键更新、设置向后兼容

    @Test("回归测试：TypeScript 项目归入代码分类、普通文件不被目录排除误伤、移除根目录同步清理工作区")
    func regressionTestsForClassificationAndRootCleanup() throws {
        let tempRoot = try makeTempDir(prefix: "regression")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let rootA = tempRoot.appendingPathComponent("rootA", isDirectory: true)
        let rootB = tempRoot.appendingPathComponent("rootB", isDirectory: true)
        let tsProject = rootA.appendingPathComponent("web-app", isDirectory: true)
        let bProject = rootB.appendingPathComponent("other-app", isDirectory: true)

        try touchFile(tsProject.appendingPathComponent("index.ts"), content: "export const a = 1;")
        try touchFile(tsProject.appendingPathComponent("app.ts"), content: "export const b = 2;")
        // 普通文件名为 build 时不应被缓存目录名排除规则误伤
        try touchFile(tsProject.appendingPathComponent("build"), content: "plain script")
        try touchFile(bProject.appendingPathComponent("deck.pptx"), content: "pptx")

        let scanner = WorkspaceScanner()
        let scanRootA = ScanRoot(path: rootA.path, mode: .subdirectories)
        let scanRootB = ScanRoot(path: rootB.path, mode: .subdirectories)

        let dbURL = tempRoot.appendingPathComponent("index.sqlite")
        let store = try DatabaseStore(databaseURL: dbURL)

        let scanBoth = scanner.scan(roots: [scanRootA, scanRootB], exclusionRules: [], skipDefaultCaches: true)
        try store.saveScanResultSync(scanBoth)

        let loadedBoth = try store.loadWorkspacesSync()
        #expect(loadedBoth.count == 2)
        let tsWS = try #require(loadedBoth.first(where: { $0.name == "web-app" }))
        #expect(tsWS.category == .code)
        #expect(tsWS.fileCount == 3)

        // 移除 rootB 后重扫，rootB 下的工作区和成品应被清理
        let scanOnlyA = scanner.scan(roots: [scanRootA], exclusionRules: [], skipDefaultCaches: true)
        try store.saveScanResultSync(scanOnlyA)

        let loadedAfterRemove = try store.loadWorkspacesSync()
        let deliverablesAfterRemove = try store.loadDeliverablesSync()
        #expect(loadedAfterRemove.count == 1)
        #expect(loadedAfterRemove.first?.name == "web-app")
        #expect(deliverablesAfterRemove.isEmpty)

        // 相同 ID 变更路径重新授权不报主键冲突
        var movedRootA = scanRootA
        movedRootA = ScanRoot(id: scanRootA.id, path: rootB.path, mode: .subdirectories)
        try store.saveScanRootSync(movedRootA)
        let rootsReloaded = try store.loadScanRootsSync()
        #expect(rootsReloaded.count == 1)
        #expect(rootsReloaded.first?.path == rootB.standardizedFileURL.path)

        // 旧版 AppSettings JSON（不含侧边栏自定义字段）应向后兼容解码
        let legacyJSON = #"{"doubleClickBehavior":"open_in_finder","uiScale":1.0,"skipDefaultCaches":true}"#
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.sidebarWidth == 232)
        #expect(decodedLegacy.sidebarConfig.sectionOrder == SidebarSectionKind.allCases)
    }

    @Test("旧版数据库结构自动迁移：存在不兼容 workspaces 表时自动备份重建并可正常写入")
    func legacyDatabaseSchemaMigration() throws {
        let tempRoot = try makeTempDir(prefix: "legacy_db")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("index.sqlite")
        // 手工写入旧版 schema（缺少 root_path 等字段）
        var rawDB: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &rawDB) == SQLITE_OK)
        let legacySQL = """
        CREATE TABLE workspaces (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL
        );
        CREATE TABLE roots (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            mode TEXT NOT NULL DEFAULT 'children',
            enabled INTEGER NOT NULL DEFAULT 1,
            bookmark BLOB,
            addedAt REAL
        );
        """
        #expect(sqlite3_exec(rawDB, legacySQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(rawDB)

        let store = try DatabaseStore(databaseURL: dbURL)
        let testRoot = ScanRoot(path: tempRoot.path, mode: .subdirectories)
        try store.saveScanRootSync(testRoot)
        let loadedRoots = try store.loadScanRootsSync()
        #expect(loadedRoots.count == 1)
    }

    @Test("二级目录懒加载：正确列出子目录与具体文件并过滤缓存与符号链接")
    func multiLevelDirectoryListing() throws {
        let tempRoot = try makeTempDir(prefix: "multilevel_dir")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let subDir = tempRoot.appendingPathComponent("docs", isDirectory: true)
        try touchFile(subDir.appendingPathComponent("spec.pdf"), content: "pdf")
        try touchFile(subDir.appendingPathComponent(".hidden.txt"), content: "hide")
        try touchFile(subDir.appendingPathComponent("node_modules/a.js"), content: "cache")

        let scanner = WorkspaceScanner()
        let topEntries = try scanner.listDirectoryEntries(at: tempRoot.path)
        #expect(topEntries.count == 1)
        #expect(topEntries.first?.isDirectory == true)
        #expect(topEntries.first?.name == "docs")

        let subEntries = try scanner.listDirectoryEntries(at: subDir.path)
        #expect(subEntries.count == 1)
        #expect(subEntries.first?.name == "spec.pdf")
        #expect(subEntries.first?.isDeliverable == true)
        #expect(AppSettings.default.doubleClickBehavior == .openInApp)
    }
}

private final class EventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [WorkspaceChangeEvent] = []

    func append(_ event: WorkspaceChangeEvent) {
        lock.lock()
        events.append(event)
        lock.unlock()
    }

    func snapshot() -> [WorkspaceChangeEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }
}
