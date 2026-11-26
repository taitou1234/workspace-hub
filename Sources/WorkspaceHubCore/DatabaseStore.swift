import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum DatabaseError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "打开索引数据库失败: \(msg)"
        case .prepareFailed(let msg): return "准备 SQL 语句失败: \(msg)"
        case .stepFailed(let msg): return "执行 SQL 语句失败: \(msg)"
        }
    }
}

public final class DatabaseStore: @unchecked Sendable {
    public static func defaultDatabaseURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("WorkspaceHub", isDirectory: true)
            .appendingPathComponent("index.sqlite", isDirectory: false)
    }

    public let databaseURL: URL
    private let queue = DispatchQueue(label: "com.workspacehub.sqlite.serial")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var db: OpaquePointer?

    public init(databaseURL: URL = DatabaseStore.defaultDatabaseURL()) throws {
        self.databaseURL = databaseURL
        queue.setSpecific(key: queueKey, value: 1)
        try syncOnQueue {
            try openAndMigrateLocked()
        }
    }

    private func syncOnQueue<T>(_ work: () throws -> T) throws -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return try work()
        }
        return try queue.sync(execute: work)
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - 异步封装（确保主线程 0 同步数据库 IO）

    private func performAsync<T: Sendable>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - 打开与建表

    private func openAndMigrateLocked() throws {
        let parentDir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "未知错误(\(rc))"
            if let handle { sqlite3_close_v2(handle) }
            throw DatabaseError.openFailed(msg)
        }
        self.db = handle

        try executeSimpleSQL("PRAGMA journal_mode=WAL;")
        try executeSimpleSQL("PRAGMA synchronous=NORMAL;")
        try executeSimpleSQL("PRAGMA foreign_keys=ON;")
        try executeSimpleSQL("PRAGMA busy_timeout=5000;")

        try migrateLegacySchemaIfNeededLocked()

        try executeSimpleSQL("""
        CREATE TABLE IF NOT EXISTS schema_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS scan_roots (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            mode TEXT NOT NULL,
            bookmark_data BLOB,
            is_enabled INTEGER NOT NULL DEFAULT 1,
            added_at REAL NOT NULL,
            bookmark_stale INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS workspaces (
            path TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            root_path TEXT NOT NULL,
            agent_source TEXT NOT NULL,
            category TEXT NOT NULL,
            file_count INTEGER NOT NULL,
            deliverable_count INTEGER NOT NULL,
            top_level_files_json TEXT NOT NULL,
            created_at REAL,
            modified_at REAL,
            last_scanned_at REAL NOT NULL,
            last_accessed_at REAL,
            alias TEXT,
            progress_status TEXT NOT NULL DEFAULT 'none',
            note TEXT,
            is_tracked INTEGER NOT NULL DEFAULT 0,
            has_unread_changes INTEGER NOT NULL DEFAULT 0,
            last_change_at REAL
        );

        CREATE INDEX IF NOT EXISTS idx_workspaces_root_path ON workspaces(root_path);
        CREATE INDEX IF NOT EXISTS idx_workspaces_tracked ON workspaces(is_tracked);

        CREATE TABLE IF NOT EXISTS deliverables (
            path TEXT PRIMARY KEY,
            workspace_path TEXT NOT NULL,
            name TEXT NOT NULL,
            file_extension TEXT NOT NULL,
            kind TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            modified_at REAL
        );

        CREATE INDEX IF NOT EXISTS idx_deliverables_workspace ON deliverables(workspace_path);

        CREATE TABLE IF NOT EXISTS workspace_changes (
            id TEXT PRIMARY KEY,
            workspace_path TEXT NOT NULL,
            summary TEXT NOT NULL,
            changed_paths_json TEXT NOT NULL,
            detected_at REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_changes_workspace_time ON workspace_changes(workspace_path, detected_at DESC);

        CREATE TABLE IF NOT EXISTS exclusion_rules (
            id TEXT PRIMARY KEY,
            pattern TEXT NOT NULL,
            kind TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """)

        try executeSimpleSQL("INSERT OR REPLACE INTO schema_meta(key, value) VALUES ('version', '1');")
    }

    /// 检测并迁移早期不兼容的旧版数据库表结构（如缺少 root_path / agent_source 列）
    private func migrateLegacySchemaIfNeededLocked() throws {
        let hasWorkspacesTable = try tableExistsLocked("workspaces")
        guard hasWorkspacesTable else { return }

        let columns = try tableColumnsLocked("workspaces")
        let requiredColumns: Set<String> = [
            "path", "root_path", "agent_source", "top_level_files_json", "progress_status", "is_tracked"
        ]
        if requiredColumns.isSubset(of: columns) {
            return
        }

        // 先保留旧库备份文件，再清理旧表并迁移旧 roots（若存在）
        let backupURL = databaseURL.deletingLastPathComponent()
            .appendingPathComponent("index.sqlite.legacy-\(Int(Date().timeIntervalSince1970)).bak")
        try? FileManager.default.copyItem(at: databaseURL, to: backupURL)

        var legacyRoots: [(id: String, path: String, mode: String, enabled: Bool, bookmark: Data?, addedAt: Double)] = []
        if try tableExistsLocked("roots") {
            let rootCols = try tableColumnsLocked("roots")
            if rootCols.contains("id") && rootCols.contains("path") {
                let stmt = try prepare("SELECT id, path, mode, enabled, bookmark, addedAt FROM roots;")
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let id = columnString(stmt, 0),
                          let path = columnString(stmt, 1) else { continue }
                    let rawMode = columnString(stmt, 2) ?? "subdirectories"
                    let mode = (rawMode == "self" || rawMode == "self_directory") ? "self_directory" : "subdirectories"
                    let enabled = sqlite3_column_int(stmt, 3) != 0
                    let bookmark = columnBlob(stmt, 4)
                    let addedAt = sqlite3_column_type(stmt, 5) == SQLITE_NULL
                        ? Date().timeIntervalSince1970
                        : sqlite3_column_double(stmt, 5)
                    legacyRoots.append((id, path, mode, enabled, bookmark, addedAt))
                }
            }
        }

        try executeSimpleSQL("""
        DROP TABLE IF EXISTS kind_stats;
        DROP TABLE IF EXISTS entries;
        DROP TABLE IF EXISTS roots;
        DROP TABLE IF EXISTS meta;
        DROP TABLE IF EXISTS workspaces;
        DROP TABLE IF EXISTS deliverables;
        DROP TABLE IF EXISTS workspace_changes;
        DROP TABLE IF EXISTS exclusion_rules;
        """)

        if !legacyRoots.isEmpty {
            try executeSimpleSQL("""
            CREATE TABLE IF NOT EXISTS scan_roots (
                id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                mode TEXT NOT NULL,
                bookmark_data BLOB,
                is_enabled INTEGER NOT NULL DEFAULT 1,
                added_at REAL NOT NULL,
                bookmark_stale INTEGER NOT NULL DEFAULT 0
            );
            """)
            for item in legacyRoots {
                let stmt = try prepare("""
                INSERT OR IGNORE INTO scan_roots (id, path, mode, bookmark_data, is_enabled, added_at, bookmark_stale)
                VALUES (?, ?, ?, ?, ?, ?, 0);
                """)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, item.id)
                bindText(stmt, 2, item.path)
                bindText(stmt, 3, item.mode)
                bindBlob(stmt, 4, item.bookmark)
                sqlite3_bind_int(stmt, 5, item.enabled ? 1 : 0)
                sqlite3_bind_double(stmt, 6, item.addedAt)
                try stepDone(stmt)
            }
        }
    }

    private func tableExistsLocked(_ name: String) throws -> Bool {
        let stmt = try prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, name)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func tableColumnsLocked(_ name: String) throws -> Set<String> {
        let stmt = try prepare("PRAGMA table_info(\(name));")
        defer { sqlite3_finalize(stmt) }
        var cols = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let colName = columnString(stmt, 1) {
                cols.insert(colName)
            }
        }
        return cols
    }

    public func currentJournalMode() throws -> String {
        try syncOnQueue {
            let stmt = try prepare("PRAGMA journal_mode;")
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return columnString(stmt, 0) ?? ""
            }
            return ""
        }
    }

    // MARK: - 扫描根目录

    public func saveScanRoot(_ root: ScanRoot) async throws {
        try await performAsync {
            try self.saveScanRootSync(root)
        }
    }

    public func saveScanRootSync(_ root: ScanRoot) throws {
        try syncOnQueue {
            try withTransaction {
                // 若新路径已被其他 id 占用，先移除旧占位记录，避免 id 主键更新或 path 唯一约束冲突
                let delConflict = try prepare("DELETE FROM scan_roots WHERE path = ? AND id != ?;")
                do {
                    defer { sqlite3_finalize(delConflict) }
                    bindText(delConflict, 1, root.path)
                    bindText(delConflict, 2, root.id.uuidString)
                    try stepDone(delConflict)
                }

                let sql = """
                INSERT INTO scan_roots (id, path, mode, bookmark_data, is_enabled, added_at, bookmark_stale)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    path = excluded.path,
                    mode = excluded.mode,
                    bookmark_data = COALESCE(excluded.bookmark_data, scan_roots.bookmark_data),
                    is_enabled = excluded.is_enabled,
                    bookmark_stale = excluded.bookmark_stale;
                """
                let stmt = try prepare(sql)
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, root.id.uuidString)
                bindText(stmt, 2, root.path)
                bindText(stmt, 3, root.mode.rawValue)
                bindBlob(stmt, 4, root.bookmarkData)
                sqlite3_bind_int(stmt, 5, root.isEnabled ? 1 : 0)
                sqlite3_bind_double(stmt, 6, root.addedAt.timeIntervalSince1970)
                sqlite3_bind_int(stmt, 7, root.bookmarkStale ? 1 : 0)
                try stepDone(stmt)
            }
        }
    }

    public func loadScanRoots() async throws -> [ScanRoot] {
        try await performAsync {
            try self.loadScanRootsSync()
        }
    }

    public func loadScanRootsSync() throws -> [ScanRoot] {
        try syncOnQueue {
            let stmt = try prepare("""
            SELECT id, path, mode, bookmark_data, is_enabled, added_at, bookmark_stale
            FROM scan_roots
            ORDER BY added_at ASC;
            """)
            defer { sqlite3_finalize(stmt) }

            var results: [ScanRoot] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnString(stmt, 0),
                      let uuid = UUID(uuidString: idStr),
                      let path = columnString(stmt, 1),
                      let modeRaw = columnString(stmt, 2),
                      let mode = ScanRootMode(rawValue: modeRaw) else {
                    continue
                }
                let bookmark = columnBlob(stmt, 3)
                let enabled = sqlite3_column_int(stmt, 4) != 0
                let addedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                let stale = sqlite3_column_int(stmt, 6) != 0

                results.append(ScanRoot(
                    id: uuid,
                    path: path,
                    mode: mode,
                    bookmarkData: bookmark,
                    isEnabled: enabled,
                    addedAt: addedAt,
                    bookmarkStale: stale
                ))
            }
            return results
        }
    }

    public func deleteScanRoot(id: UUID) async throws {
        try await performAsync {
            try self.deleteScanRootSync(id: id)
        }
    }

    public func deleteScanRootSync(id: UUID) throws {
        try syncOnQueue {
            let stmt = try prepare("DELETE FROM scan_roots WHERE id = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            try stepDone(stmt)
        }
    }

    // MARK: - 扫描结果持久化（保留用户本地工作流元数据）

    public func saveScanResult(_ result: ScanResult) async throws {
        try await performAsync {
            try self.saveScanResultSync(result)
        }
    }

    public func saveScanResultSync(_ result: ScanResult) throws {
        try syncOnQueue {
            try withTransaction {
                let restrictedRootSet = Set(result.restrictedPaths.map { $0.path })
                let activeWorkspacePaths = Set(result.workspaces.map { $0.path })

                // 清理所有已移除、停用或目录内已不存在的旧工作区（仅保留因隐私受限而暂时无法扫描的根目录历史数据）
                var toDelete: [String] = []
                do {
                    let existingStmt = try prepare("SELECT path, root_path FROM workspaces;")
                    defer { sqlite3_finalize(existingStmt) }
                    while sqlite3_step(existingStmt) == SQLITE_ROW {
                        if let path = columnString(existingStmt, 0),
                           let rootPath = columnString(existingStmt, 1) {
                            let isUnderRestrictedRoot = restrictedRootSet.contains(rootPath)
                                || restrictedRootSet.contains(where: { path == $0 || path.hasPrefix($0 + "/") })
                            if !isUnderRestrictedRoot && !activeWorkspacePaths.contains(path) {
                                toDelete.append(path)
                            }
                        }
                    }
                }

                for stalePath in toDelete {
                    do {
                        let delWs = try prepare("DELETE FROM workspaces WHERE path = ?;")
                        defer { sqlite3_finalize(delWs) }
                        bindText(delWs, 1, stalePath)
                        try stepDone(delWs)
                    }
                    do {
                        let delDeliv = try prepare("DELETE FROM deliverables WHERE workspace_path = ?;")
                        defer { sqlite3_finalize(delDeliv) }
                        bindText(delDeliv, 1, stalePath)
                        try stepDone(delDeliv)
                    }
                }

                // Upsert 工作区：仅刷新扫描派生字段，绝对保留用户设置的别名/状态/备注/追踪状态/访问记录
                let upsertWsSQL = """
                INSERT INTO workspaces (
                    path, name, root_path, agent_source, category,
                    file_count, deliverable_count, top_level_files_json,
                    created_at, modified_at, last_scanned_at, last_accessed_at,
                    alias, progress_status, note, is_tracked, has_unread_changes, last_change_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    name = excluded.name,
                    root_path = excluded.root_path,
                    agent_source = excluded.agent_source,
                    category = excluded.category,
                    file_count = excluded.file_count,
                    deliverable_count = excluded.deliverable_count,
                    top_level_files_json = excluded.top_level_files_json,
                    created_at = excluded.created_at,
                    modified_at = excluded.modified_at,
                    last_scanned_at = excluded.last_scanned_at;
                """

                let encoder = JSONEncoder()
                for ws in result.workspaces {
                    let stmt = try prepare(upsertWsSQL)
                    defer { sqlite3_finalize(stmt) }
                    let topFilesData = (try? encoder.encode(ws.topLevelFiles)) ?? Data("[]".utf8)
                    let topFilesJSON = String(data: topFilesData, encoding: .utf8) ?? "[]"

                    bindText(stmt, 1, ws.path)
                    bindText(stmt, 2, ws.name)
                    bindText(stmt, 3, ws.rootPath)
                    bindText(stmt, 4, ws.agentSource.rawValue)
                    bindText(stmt, 5, ws.category.rawValue)
                    sqlite3_bind_int(stmt, 6, Int32(ws.fileCount))
                    sqlite3_bind_int(stmt, 7, Int32(ws.deliverableCount))
                    bindText(stmt, 8, topFilesJSON)
                    bindNullableDate(stmt, 9, ws.createdAt)
                    bindNullableDate(stmt, 10, ws.modifiedAt)
                    sqlite3_bind_double(stmt, 11, ws.lastScannedAt.timeIntervalSince1970)
                    bindNullableDate(stmt, 12, ws.lastAccessedAt)
                    bindNullableText(stmt, 13, ws.alias)
                    bindText(stmt, 14, ws.progressStatus.rawValue)
                    bindNullableText(stmt, 15, ws.note)
                    sqlite3_bind_int(stmt, 16, ws.isTracked ? 1 : 0)
                    sqlite3_bind_int(stmt, 17, ws.hasUnreadChanges ? 1 : 0)
                    bindNullableDate(stmt, 18, ws.lastChangeAt)
                    try stepDone(stmt)
                }

                // 刷新本次扫描到的工作区对应成品文件
                for wsPath in activeWorkspacePaths {
                    let delDeliv = try prepare("DELETE FROM deliverables WHERE workspace_path = ?;")
                    defer { sqlite3_finalize(delDeliv) }
                    bindText(delDeliv, 1, wsPath)
                    try stepDone(delDeliv)
                }

                let upsertDelivSQL = """
                INSERT OR REPLACE INTO deliverables (
                    path, workspace_path, name, file_extension, kind, size_bytes, modified_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                """
                for item in result.deliverables {
                    let stmt = try prepare(upsertDelivSQL)
                    defer { sqlite3_finalize(stmt) }
                    bindText(stmt, 1, item.path)
                    bindText(stmt, 2, item.workspacePath)
                    bindText(stmt, 3, item.name)
                    bindText(stmt, 4, item.fileExtension)
                    bindText(stmt, 5, item.kind.rawValue)
                    sqlite3_bind_int64(stmt, 6, item.sizeBytes)
                    bindNullableDate(stmt, 7, item.modifiedAt)
                    try stepDone(stmt)
                }
            }
        }
    }

    // MARK: - 读取工作区与成品

    public func loadWorkspaces() async throws -> [WorkspaceRecord] {
        try await performAsync {
            try self.loadWorkspacesSync()
        }
    }

    public func loadWorkspacesSync() throws -> [WorkspaceRecord] {
        try syncOnQueue {
            let stmt = try prepare("""
            SELECT path, name, root_path, agent_source, category,
                   file_count, deliverable_count, top_level_files_json,
                   created_at, modified_at, last_scanned_at, last_accessed_at,
                   alias, progress_status, note, is_tracked, has_unread_changes, last_change_at
            FROM workspaces;
            """)
            defer { sqlite3_finalize(stmt) }

            let decoder = JSONDecoder()
            var list: [WorkspaceRecord] = []

            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let path = columnString(stmt, 0),
                      let name = columnString(stmt, 1),
                      let rootPath = columnString(stmt, 2),
                      let sourceRaw = columnString(stmt, 3),
                      let categoryRaw = columnString(stmt, 4) else {
                    continue
                }

                let agentSource = AgentSource(rawValue: sourceRaw) ?? .other
                let category = WorkspaceCategory(rawValue: categoryRaw) ?? .mixed
                let fileCount = Int(sqlite3_column_int(stmt, 5))
                let deliverableCount = Int(sqlite3_column_int(stmt, 6))
                let topJSON = columnString(stmt, 7) ?? "[]"
                let topFiles = (try? decoder.decode([String].self, from: Data(topJSON.utf8))) ?? []

                let createdAt = columnNullableDate(stmt, 8)
                let modifiedAt = columnNullableDate(stmt, 9)
                let lastScannedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
                let lastAccessedAt = columnNullableDate(stmt, 11)
                let alias = columnString(stmt, 12)
                let progressRaw = columnString(stmt, 13) ?? ProgressStatus.none.rawValue
                let progressStatus = ProgressStatus(rawValue: progressRaw) ?? .none
                let note = columnString(stmt, 14)
                let isTracked = sqlite3_column_int(stmt, 15) != 0
                let hasUnread = sqlite3_column_int(stmt, 16) != 0
                let lastChangeAt = columnNullableDate(stmt, 17)

                list.append(WorkspaceRecord(
                    path: path,
                    name: name,
                    rootPath: rootPath,
                    agentSource: agentSource,
                    category: category,
                    fileCount: fileCount,
                    deliverableCount: deliverableCount,
                    topLevelFiles: topFiles,
                    createdAt: createdAt,
                    modifiedAt: modifiedAt,
                    lastScannedAt: lastScannedAt,
                    lastAccessedAt: lastAccessedAt,
                    alias: alias,
                    progressStatus: progressStatus,
                    note: note,
                    isTracked: isTracked,
                    hasUnreadChanges: hasUnread,
                    lastChangeAt: lastChangeAt
                ))
            }
            return list
        }
    }

    public func loadDeliverables() async throws -> [DeliverableArtifact] {
        try await performAsync {
            try self.loadDeliverablesSync()
        }
    }

    public func loadDeliverablesSync() throws -> [DeliverableArtifact] {
        try syncOnQueue {
            let stmt = try prepare("""
            SELECT path, workspace_path, name, file_extension, kind, size_bytes, modified_at
            FROM deliverables;
            """)
            defer { sqlite3_finalize(stmt) }

            var items: [DeliverableArtifact] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let path = columnString(stmt, 0),
                      let wsPath = columnString(stmt, 1),
                      let name = columnString(stmt, 2),
                      let ext = columnString(stmt, 3),
                      let kindRaw = columnString(stmt, 4) else {
                    continue
                }
                let kind = DeliverableKind(rawValue: kindRaw) ?? .other
                let sizeBytes = sqlite3_column_int64(stmt, 5)
                let modDate = columnNullableDate(stmt, 6)

                items.append(DeliverableArtifact(
                    path: path,
                    workspacePath: wsPath,
                    name: name,
                    fileExtension: ext,
                    kind: kind,
                    sizeBytes: sizeBytes,
                    modifiedAt: modDate
                ))
            }
            return items
        }
    }

    // MARK: - 本地工作流元数据与追踪事件

    public func updateWorkspaceWorkflow(
        path: String,
        alias: String?,
        progressStatus: ProgressStatus,
        note: String?,
        isTracked: Bool
    ) async throws {
        try await performAsync {
            try self.updateWorkspaceWorkflowSync(
                path: path,
                alias: alias,
                progressStatus: progressStatus,
                note: note,
                isTracked: isTracked
            )
        }
    }

    public func updateWorkspaceWorkflowSync(
        path: String,
        alias: String?,
        progressStatus: ProgressStatus,
        note: String?,
        isTracked: Bool
    ) throws {
        try syncOnQueue {
            let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
            let stmt = try prepare("""
            UPDATE workspaces
            SET alias = ?, progress_status = ?, note = ?, is_tracked = ?
            WHERE path = ?;
            """)
            defer { sqlite3_finalize(stmt) }
            let trimmedAlias = alias?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedAlias = (trimmedAlias?.isEmpty == true) ? nil : trimmedAlias
            let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedNote = (trimmedNote?.isEmpty == true) ? nil : trimmedNote

            bindNullableText(stmt, 1, normalizedAlias)
            bindText(stmt, 2, progressStatus.rawValue)
            bindNullableText(stmt, 3, normalizedNote)
            sqlite3_bind_int(stmt, 4, isTracked ? 1 : 0)
            bindText(stmt, 5, stdPath)
            try stepDone(stmt)
        }
    }

    public func recordWorkspaceAccess(path: String, accessedAt: Date = Date()) async throws {
        try await performAsync {
            try self.recordWorkspaceAccessSync(path: path, accessedAt: accessedAt)
        }
    }

    public func recordWorkspaceAccessSync(path: String, accessedAt: Date = Date()) throws {
        try syncOnQueue {
            let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
            let stmt = try prepare("""
            UPDATE workspaces
            SET last_accessed_at = ?, has_unread_changes = 0
            WHERE path = ?;
            """)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, accessedAt.timeIntervalSince1970)
            bindText(stmt, 2, stdPath)
            try stepDone(stmt)
        }
    }

    public func recordWorkspaceChange(_ event: WorkspaceChangeEvent, markUnread: Bool = true) async throws {
        try await performAsync {
            try self.recordWorkspaceChangeSync(event, markUnread: markUnread)
        }
    }

    public func recordWorkspaceChangeSync(_ event: WorkspaceChangeEvent, markUnread: Bool = true) throws {
        try syncOnQueue {
            try withTransaction {
                let encoder = JSONEncoder()
                let data = (try? encoder.encode(event.changedPaths)) ?? Data("[]".utf8)
                let pathsJSON = String(data: data, encoding: .utf8) ?? "[]"

                let insertStmt = try prepare("""
                INSERT INTO workspace_changes (id, workspace_path, summary, changed_paths_json, detected_at)
                VALUES (?, ?, ?, ?, ?);
                """)
                defer { sqlite3_finalize(insertStmt) }
                bindText(insertStmt, 1, event.id.uuidString)
                bindText(insertStmt, 2, event.workspacePath)
                bindText(insertStmt, 3, event.summary)
                bindText(insertStmt, 4, pathsJSON)
                sqlite3_bind_double(insertStmt, 5, event.detectedAt.timeIntervalSince1970)
                try stepDone(insertStmt)

                let updateStmt = try prepare("""
                UPDATE workspaces
                SET last_change_at = ?,
                    has_unread_changes = CASE WHEN ? = 1 THEN 1 ELSE has_unread_changes END
                WHERE path = ?;
                """)
                defer { sqlite3_finalize(updateStmt) }
                sqlite3_bind_double(updateStmt, 1, event.detectedAt.timeIntervalSince1970)
                sqlite3_bind_int(updateStmt, 2, markUnread ? 1 : 0)
                bindText(updateStmt, 3, event.workspacePath)
                try stepDone(updateStmt)
            }
        }
    }

    public func markWorkspaceChangesRead(path: String) async throws {
        try await performAsync {
            try self.markWorkspaceChangesReadSync(path: path)
        }
    }

    public func markWorkspaceChangesReadSync(path: String) throws {
        try syncOnQueue {
            let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
            let stmt = try prepare("UPDATE workspaces SET has_unread_changes = 0 WHERE path = ?;")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, stdPath)
            try stepDone(stmt)
        }
    }

    public func loadChangeEvents(workspacePath: String, limit: Int = 30) async throws -> [WorkspaceChangeEvent] {
        try await performAsync {
            try self.loadChangeEventsSync(workspacePath: workspacePath, limit: limit)
        }
    }

    public func loadChangeEventsSync(workspacePath: String, limit: Int = 30) throws -> [WorkspaceChangeEvent] {
        try syncOnQueue {
            let stdPath = URL(fileURLWithPath: workspacePath).standardizedFileURL.path
            let stmt = try prepare("""
            SELECT id, workspace_path, summary, changed_paths_json, detected_at
            FROM workspace_changes
            WHERE workspace_path = ?
            ORDER BY detected_at DESC
            LIMIT ?;
            """)
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, stdPath)
            sqlite3_bind_int(stmt, 2, Int32(limit))

            let decoder = JSONDecoder()
            var list: [WorkspaceChangeEvent] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnString(stmt, 0),
                      let uuid = UUID(uuidString: idStr),
                      let wsPath = columnString(stmt, 1),
                      let summary = columnString(stmt, 2) else {
                    continue
                }
                let json = columnString(stmt, 3) ?? "[]"
                let paths = (try? decoder.decode([String].self, from: Data(json.utf8))) ?? []
                let detectedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))

                list.append(WorkspaceChangeEvent(
                    id: uuid,
                    workspacePath: wsPath,
                    summary: summary,
                    changedPaths: paths,
                    detectedAt: detectedAt
                ))
            }
            return list
        }
    }

    // MARK: - 排除规则与设置

    public func saveExclusionRules(_ rules: [ExclusionRule]) async throws {
        try await performAsync {
            try self.saveExclusionRulesSync(rules)
        }
    }

    public func saveExclusionRulesSync(_ rules: [ExclusionRule]) throws {
        try syncOnQueue {
            try withTransaction {
                try executeSimpleSQL("DELETE FROM exclusion_rules;")
                for rule in rules where !rule.pattern.isEmpty {
                    let stmt = try prepare("INSERT INTO exclusion_rules (id, pattern, kind) VALUES (?, ?, ?);")
                    defer { sqlite3_finalize(stmt) }
                    bindText(stmt, 1, rule.id.uuidString)
                    bindText(stmt, 2, rule.pattern)
                    bindText(stmt, 3, rule.kind.rawValue)
                    try stepDone(stmt)
                }
            }
        }
    }

    public func loadExclusionRules() async throws -> [ExclusionRule] {
        try await performAsync {
            try self.loadExclusionRulesSync()
        }
    }

    public func loadExclusionRulesSync() throws -> [ExclusionRule] {
        try syncOnQueue {
            let stmt = try prepare("SELECT id, pattern, kind FROM exclusion_rules;")
            defer { sqlite3_finalize(stmt) }
            var rules: [ExclusionRule] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnString(stmt, 0),
                      let uuid = UUID(uuidString: idStr),
                      let pattern = columnString(stmt, 1),
                      let kindRaw = columnString(stmt, 2),
                      let kind = ExclusionKind(rawValue: kindRaw) else {
                    continue
                }
                rules.append(ExclusionRule(id: uuid, pattern: pattern, kind: kind))
            }
            return rules
        }
    }

    public func saveAppSettings(_ settings: AppSettings) async throws {
        try await performAsync {
            try self.saveAppSettingsSync(settings)
        }
    }

    public func saveAppSettingsSync(_ settings: AppSettings) throws {
        try syncOnQueue {
            let data = try JSONEncoder().encode(settings)
            let json = String(data: data, encoding: .utf8) ?? "{}"
            let stmt = try prepare("INSERT OR REPLACE INTO app_settings (key, value) VALUES ('app_settings', ?);")
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, json)
            try stepDone(stmt)
        }
    }

    public func loadAppSettings() async throws -> AppSettings {
        try await performAsync {
            try self.loadAppSettingsSync()
        }
    }

    public func loadAppSettingsSync() throws -> AppSettings {
        try syncOnQueue {
            let stmt = try prepare("SELECT value FROM app_settings WHERE key = 'app_settings';")
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW,
               let json = columnString(stmt, 0),
               let decoded = try? JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)) {
                return decoded
            }
            return .default
        }
    }

    // MARK: - SQLite 底层工具

    private func executeSimpleSQL(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQL 错误(\(rc))"
            sqlite3_free(errMsg)
            throw DatabaseError.stepFailed(msg)
        }
    }

    private func withTransaction(_ body: () throws -> Void) throws {
        try executeSimpleSQL("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try body()
            try executeSimpleSQL("COMMIT;")
        } catch {
            try? executeSimpleSQL("ROLLBACK;")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "prepare error \(rc)"
            throw DatabaseError.prepareFailed(msg)
        }
        return stmt
    }

    private func stepDone(_ stmt: OpaquePointer) throws {
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "step error \(rc)"
            throw DatabaseError.stepFailed(msg)
        }
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
    }

    private func bindNullableText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            bindText(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindNullableDate(_ stmt: OpaquePointer, _ index: Int32, _ date: Date?) {
        if let date {
            sqlite3_bind_double(stmt, index, date.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindBlob(_ stmt: OpaquePointer, _ index: Int32, _ data: Data?) {
        guard let data else {
            sqlite3_bind_null(stmt, index)
            return
        }
        _ = data.withUnsafeBytes { rawBuffer in
            sqlite3_bind_blob(stmt, index, rawBuffer.baseAddress, Int32(data.count), SQLITE_TRANSIENT_DESTRUCTOR)
        }
    }

    private func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    private func columnBlob(_ stmt: OpaquePointer, _ index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, index) else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return Data(bytes: ptr, count: count)
    }

    private func columnNullableDate(_ stmt: OpaquePointer, _ index: Int32) -> Date? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
            return nil
        }
        let seconds = sqlite3_column_double(stmt, index)
        return Date(timeIntervalSince1970: seconds)
    }
}
