import Foundation

public enum ScannerTimestampPolicy {
    /// 缺失时间戳绝不做 1970 年回退；仅保留真实的非空时间戳
    public static func sanitize(_ date: Date?) -> Date? {
        guard let date else { return nil }
        return date
    }

    public static func latestDate(directoryDate: Date?, fileDates: [Date?]) -> Date? {
        var latest = sanitize(directoryDate)
        for candidate in fileDates {
            guard let valid = sanitize(candidate) else { continue }
            if let current = latest {
                if valid > current { latest = valid }
            } else {
                latest = valid
            }
        }
        return latest
    }
}

public final class WorkspaceScanner: @unchecked Sendable {
    public static let defaultBuiltInExcludedDirectoryNames: Set<String> = [
        "node_modules",
        ".build",
        "dist",
        "build",
        "target",
        "deriveddata",
        ".git",
        ".svn",
        ".hg",
        ".venv",
        "venv",
        "__pycache__",
        ".next",
        ".nuxt",
        ".cache",
        ".tmp",
        ".gradle",
        ".idea"
    ]

    public static let knownPackageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "xpc",
        "appex", "prefpane", "qlgenerator", "mdimporter",
        "xcodeproj", "xcworkspace", "playground", "rtfd",
        "scnassets", "reality"
    ]

    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    // MARK: - 嵌套根目录去重（外层优先）

    public struct ResolvedRootsResult: Equatable, Sendable {
        public let effectiveRoots: [ScanRoot]
        public let deduplicatedPaths: [String]
    }

    /// 对启用的扫描根目录进行规范化并按「外层优先」去重。
    public static func resolveEffectiveRoots(_ roots: [ScanRoot]) -> ResolvedRootsResult {
        let enabledRoots = roots.filter { $0.isEnabled }
        let normalized = enabledRoots.map { root -> ScanRoot in
            var copy = root
            let stdPath = URL(fileURLWithPath: root.path).standardizedFileURL.path
            copy = ScanRoot(
                id: root.id,
                path: stdPath,
                mode: root.mode,
                bookmarkData: root.bookmarkData,
                isEnabled: root.isEnabled,
                addedAt: root.addedAt,
                bookmarkStale: root.bookmarkStale
            )
            return copy
        }

        // 路径组件数少（外层）优先；相同路径下先添加的优先（若模式不同，subdirectories 覆盖范围与 selfDirectory 相同）
        let sorted = normalized.sorted { lhs, rhs in
            let lhsDepth = pathComponentsCount(lhs.path)
            let rhsDepth = pathComponentsCount(rhs.path)
            if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
            if lhs.path != rhs.path { return lhs.path < rhs.path }
            return lhs.addedAt < rhs.addedAt
        }

        var effective: [ScanRoot] = []
        var deduplicated: [String] = []

        for candidate in sorted {
            let isCoveredByOuter = effective.contains { outer in
                isSameOrNested(childPath: candidate.path, parentPath: outer.path)
            }
            if isCoveredByOuter {
                deduplicated.append(candidate.path)
            } else {
                effective.append(candidate)
            }
        }

        return ResolvedRootsResult(effectiveRoots: effective, deduplicatedPaths: deduplicated)
    }

    private static func pathComponentsCount(_ path: String) -> Int {
        URL(fileURLWithPath: path).standardizedFileURL.pathComponents.count
    }

    private static func isSameOrNested(childPath: String, parentPath: String) -> Bool {
        if childPath == parentPath { return true }
        if parentPath == "/" { return childPath.hasPrefix("/") }
        return childPath.hasPrefix(parentPath + "/")
    }

    // MARK: - 执行全量扫描

    public func scan(
        roots: [ScanRoot],
        exclusionRules: [ExclusionRule],
        skipDefaultCaches: Bool,
        existingMetadataByPath: [String: WorkspaceRecord] = [:],
        onProgress: (@Sendable (ScanProgressSnapshot) -> Void)? = nil
    ) -> ScanResult {
        let resolution = Self.resolveEffectiveRoots(roots)
        let effectiveRoots = resolution.effectiveRoots

        var workspaces: [WorkspaceRecord] = []
        var seenWorkspacePaths = Set<String>()
        var allDeliverables: [DeliverableArtifact] = []
        var restrictedPaths: [TCCRestrictedPath] = []
        var seenRestrictedPaths = Set<String>()

        func recordRestriction(_ path: String, reason: String) {
            let std = URL(fileURLWithPath: path).standardizedFileURL.path
            if seenRestrictedPaths.insert(std).inserted {
                restrictedPaths.append(TCCRestrictedPath(path: std, reason: reason))
            }
        }

        onProgress?(ScanProgressSnapshot(
            isScanning: true,
            scannedRootCount: 0,
            totalRootCount: effectiveRoots.count,
            discoveredWorkspaceCount: 0,
            currentPath: ""
        ))

        for (index, root) in effectiveRoots.enumerated() {
            let rootURL = URL(fileURLWithPath: root.path)
            onProgress?(ScanProgressSnapshot(
                isScanning: true,
                scannedRootCount: index,
                totalRootCount: effectiveRoots.count,
                discoveredWorkspaceCount: workspaces.count,
                currentPath: root.path
            ))

            // 若根目录本身是符号链接，不跟随
            if isSymbolicLink(at: rootURL) {
                continue
            }

            switch root.mode {
            case .selfDirectory:
                let canonical = rootURL.standardizedFileURL.path
                guard seenWorkspacePaths.insert(canonical).inserted else { continue }
                if let outcome = scanSingleWorkspace(
                    workspaceURL: rootURL,
                    rootPath: root.path,
                    exclusionRules: exclusionRules,
                    skipDefaultCaches: skipDefaultCaches,
                    existingMetadata: existingMetadataByPath[canonical],
                    onRestricted: recordRestriction
                ) {
                    workspaces.append(outcome.workspace)
                    allDeliverables.append(contentsOf: outcome.deliverables)
                }

            case .subdirectories:
                let childURLs: [URL]
                do {
                    childURLs = try listDirectory(at: rootURL)
                } catch {
                    if isPermissionDeniedError(error) {
                        recordRestriction(root.path, reason: error.localizedDescription)
                    }
                    continue
                }

                for childURL in childURLs {
                    let name = childURL.lastPathComponent
                    if name.hasPrefix(".") { continue }
                    if isSymbolicLink(at: childURL) { continue }
                    if isPackage(at: childURL) { continue }
                    guard isDirectory(at: childURL) else { continue }
                    if isExcluded(url: childURL, isDirectory: true, rules: exclusionRules, skipDefaultCaches: skipDefaultCaches) {
                        continue
                    }

                    let canonical = childURL.standardizedFileURL.path
                    guard seenWorkspacePaths.insert(canonical).inserted else { continue }

                    if let outcome = scanSingleWorkspace(
                        workspaceURL: childURL,
                        rootPath: root.path,
                        exclusionRules: exclusionRules,
                        skipDefaultCaches: skipDefaultCaches,
                        existingMetadata: existingMetadataByPath[canonical],
                        onRestricted: recordRestriction
                    ) {
                        workspaces.append(outcome.workspace)
                        allDeliverables.append(contentsOf: outcome.deliverables)
                    }
                }
            }

            onProgress?(ScanProgressSnapshot(
                isScanning: true,
                scannedRootCount: index + 1,
                totalRootCount: effectiveRoots.count,
                discoveredWorkspaceCount: workspaces.count,
                currentPath: root.path
            ))
        }

        let deduplicatedDeliverables = DeliverableDetector.deduplicate(allDeliverables)

        onProgress?(ScanProgressSnapshot.idle)

        return ScanResult(
            effectiveRoots: effectiveRoots,
            deduplicatedRootPaths: resolution.deduplicatedPaths,
            workspaces: workspaces,
            deliverables: deduplicatedDeliverables,
            restrictedPaths: restrictedPaths,
            completedAt: Date()
        )
    }

    // MARK: - 单个工作区只读扫描

    private struct SingleWorkspaceOutcome {
        let workspace: WorkspaceRecord
        let deliverables: [DeliverableArtifact]
    }

    private func scanSingleWorkspace(
        workspaceURL: URL,
        rootPath: String,
        exclusionRules: [ExclusionRule],
        skipDefaultCaches: Bool,
        existingMetadata: WorkspaceRecord?,
        onRestricted: (String, String) -> Void
    ) -> SingleWorkspaceOutcome? {
        guard !isSymbolicLink(at: workspaceURL) else { return nil }

        let dirValues = try? workspaceURL.resourceValues(forKeys: [
            .isDirectoryKey,
            .creationDateKey,
            .contentModificationDateKey
        ])
        guard dirValues?.isDirectory == true else { return nil }

        let dirCreatedAt = ScannerTimestampPolicy.sanitize(dirValues?.creationDate)
        let dirModifiedAt = ScannerTimestampPolicy.sanitize(dirValues?.contentModificationDate)

        // 读取工作区顶层条目（用于来源标记探测 + 顶层文件名展示）
        let topEntries: [URL]
        do {
            topEntries = try listDirectory(at: workspaceURL)
        } catch {
            if isPermissionDeniedError(error) {
                onRestricted(workspaceURL.path, error.localizedDescription)
            }
            return nil
        }

        let topLevelNamesAll = Set(topEntries.map { $0.lastPathComponent })
        let agentSource = AgentSourceDetector.detect(
            workspaceURL: workspaceURL,
            rootPath: rootPath,
            topLevelEntryNames: topLevelNamesAll
        )

        var visibleTopLevelFiles: [String] = []
        for entry in topEntries {
            let name = entry.lastPathComponent
            if name.hasPrefix(".") { continue }
            if isSymbolicLink(at: entry) { continue }
            let entryValues = try? entry.resourceValues(forKeys: [.isDirectoryKey])
            if isExcluded(url: entry, isDirectory: entryValues?.isDirectory == true, rules: exclusionRules, skipDefaultCaches: skipDefaultCaches) { continue }
            visibleTopLevelFiles.append(name)
        }
        visibleTopLevelFiles.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        if visibleTopLevelFiles.count > 40 {
            visibleTopLevelFiles = Array(visibleTopLevelFiles.prefix(40))
        }

        // BFS 迭代遍历工作区内部（严格跳过符号链接、包目录内部、缓存目录与隐藏文件）
        var queue: [URL] = [workspaceURL]
        var queueIndex = 0
        var fileCount = 0
        var bucketCounts: [CategoryClassifier.Bucket: Int] = [:]
        var deliverables: [DeliverableArtifact] = []
        var latestFileModDate: Date? = nil
        var visitedDirectories = Set<String>()
        visitedDirectories.insert(workspaceURL.standardizedFileURL.path)

        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]

        while queueIndex < queue.count {
            let currentDir = queue[queueIndex]
            queueIndex += 1
            let children: [URL]
            do {
                children = try fileManager.contentsOfDirectory(
                    at: currentDir,
                    includingPropertiesForKeys: Array(resourceKeys),
                    options: []
                )
            } catch {
                if isPermissionDeniedError(error) {
                    onRestricted(currentDir.path, error.localizedDescription)
                }
                continue
            }

            for child in children {
                let name = child.lastPathComponent
                // 跳过隐藏文件与隐藏目录（如 .DS_Store, .git 等）
                if name.hasPrefix(".") { continue }

                // 绝不跟随符号链接
                if isSymbolicLink(at: child) { continue }

                let values = try? child.resourceValues(forKeys: resourceKeys)
                if values?.isSymbolicLink == true { continue }

                // 排除构建缓存或自定义规则命中的目录/路径
                if isExcluded(url: child, isDirectory: values?.isDirectory == true, rules: exclusionRules, skipDefaultCaches: skipDefaultCaches) {
                    continue
                }

                let childModDate = ScannerTimestampPolicy.sanitize(values?.contentModificationDate)
                if let childModDate {
                    if let currentLatest = latestFileModDate {
                        if childModDate > currentLatest { latestFileModDate = childModDate }
                    } else {
                        latestFileModDate = childModDate
                    }
                }

                // .app / .bundle 等包目录按整体计为单个条目，不展开内部文件
                if isPackage(at: child, resourceValues: values) {
                    fileCount += 1
                    let ext = child.pathExtension
                    let bucket = CategoryClassifier.bucket(forExtension: ext, fileName: name)
                    bucketCounts[bucket, default: 0] += 1
                    continue
                }

                if values?.isDirectory == true {
                    let canonicalChild = child.standardizedFileURL.path
                    if visitedDirectories.insert(canonicalChild).inserted {
                        queue.append(child)
                    }
                    continue
                }

                // 普通文件计入统计与成品探测
                fileCount += 1
                let ext = child.pathExtension
                let bucket = CategoryClassifier.bucket(forExtension: ext, fileName: name)
                bucketCounts[bucket, default: 0] += 1

                if let kind = DeliverableDetector.deliverableKind(forExtension: ext) {
                    let size = Int64(values?.fileSize ?? 0)
                    deliverables.append(DeliverableArtifact(
                        path: child.path,
                        workspacePath: workspaceURL.path,
                        name: name,
                        fileExtension: ext,
                        kind: kind,
                        sizeBytes: size,
                        modifiedAt: childModDate
                    ))
                }
            }
        }

        let category = CategoryClassifier.classify(totalFileCount: fileCount, bucketCounts: bucketCounts)
        let deduplicatedDeliverables = DeliverableDetector.deduplicate(deliverables)
        let finalModifiedAt = ScannerTimestampPolicy.latestDate(
            directoryDate: dirModifiedAt,
            fileDates: [latestFileModDate]
        )

        let workspace = WorkspaceRecord(
            path: workspaceURL.path,
            name: workspaceURL.lastPathComponent,
            rootPath: rootPath,
            agentSource: agentSource,
            category: category,
            fileCount: fileCount,
            deliverableCount: deduplicatedDeliverables.count,
            topLevelFiles: visibleTopLevelFiles,
            createdAt: dirCreatedAt,
            modifiedAt: finalModifiedAt,
            lastScannedAt: Date(),
            lastAccessedAt: existingMetadata?.lastAccessedAt,
            alias: existingMetadata?.alias,
            progressStatus: existingMetadata?.progressStatus ?? .none,
            note: existingMetadata?.note,
            isTracked: existingMetadata?.isTracked ?? false,
            hasUnreadChanges: existingMetadata?.hasUnreadChanges ?? false,
            lastChangeAt: existingMetadata?.lastChangeAt
        )

        return SingleWorkspaceOutcome(workspace: workspace, deliverables: deduplicatedDeliverables)
    }

    // MARK: - 任意目录层级懒加载（用于应用内浏览与右侧详情树形展开，绝对只读）

    public func listTopLevelEntries(
        of workspacePath: String,
        exclusionRules: [ExclusionRule] = [],
        skipDefaultCaches: Bool = true
    ) throws -> [WorkspaceTopEntry] {
        try listDirectoryEntries(
            at: workspacePath,
            exclusionRules: exclusionRules,
            skipDefaultCaches: skipDefaultCaches
        )
    }

    public func listDirectoryEntries(
        at directoryPath: String,
        exclusionRules: [ExclusionRule] = [],
        skipDefaultCaches: Bool = true
    ) throws -> [WorkspaceTopEntry] {
        let url = URL(fileURLWithPath: directoryPath)
        guard !isSymbolicLink(at: url) else { return [] }

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        let items = try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])

        var result: [WorkspaceTopEntry] = []
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix(".") { continue }
            if isSymbolicLink(at: item) { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            let pkg = isPackage(at: item, resourceValues: values)
            let isDir = (values?.isDirectory == true) && !pkg
            if isExcluded(url: item, isDirectory: values?.isDirectory == true, rules: exclusionRules, skipDefaultCaches: skipDefaultCaches) { continue }
            let isDeliv = !isDir && !pkg && DeliverableDetector.isDeliverable(fileName: name)
            let size: Int64? = (isDir || pkg) ? nil : values?.fileSize.map { Int64($0) }
            let modDate = ScannerTimestampPolicy.sanitize(values?.contentModificationDate)

            result.append(WorkspaceTopEntry(
                name: name,
                path: item.standardizedFileURL.path,
                isDirectory: isDir,
                isPackage: pkg,
                isDeliverable: isDeliv,
                sizeBytes: size,
                modifiedAt: modDate
            ))
        }

        return result.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - 辅助判断

    private func listDirectory(at url: URL) throws -> [URL] {
        try fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
            options: []
        )
    }

    private func isSymbolicLink(at url: URL) -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                return true
            }
        }
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return values?.isSymbolicLink == true
    }

    private func isDirectory(at url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        return values?.isDirectory == true
    }

    private func isPackage(at url: URL, resourceValues: URLResourceValues? = nil) -> Bool {
        if resourceValues?.isPackage == true {
            return true
        }
        if let values = try? url.resourceValues(forKeys: [.isPackageKey]), values.isPackage == true {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return Self.knownPackageExtensions.contains(ext)
    }

    private func isExcluded(url: URL, isDirectory: Bool, rules: [ExclusionRule], skipDefaultCaches: Bool) -> Bool {
        let nameLower = url.lastPathComponent.lowercased()
        let pathStd = url.standardizedFileURL.path

        if isDirectory && skipDefaultCaches && Self.defaultBuiltInExcludedDirectoryNames.contains(nameLower) {
            return true
        }

        for rule in rules {
            let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty else { continue }

            switch rule.kind {
            case .directoryName:
                if isDirectory && nameLower == pattern.lowercased() {
                    return true
                }
            case .absolutePath:
                let ruleStd = URL(fileURLWithPath: pattern).standardizedFileURL.path
                if pathStd == ruleStd || pathStd.hasPrefix(ruleStd + "/") {
                    return true
                }
            }
        }
        return false
    }

    private func isPermissionDeniedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isPermissionDeniedError(underlying)
        }
        return false
    }
}
