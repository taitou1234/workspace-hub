import CoreServices
import Foundation

public enum FSEventNoiseFilter {
    private static let exactNoiseNames: Set<String> = [
        ".ds_store",
        ".localized",
        "icon\r",
        ".spotlight-v100",
        ".trashes",
        ".fseventsd",
        ".temporaryitems",
        ".documentrevisions-v100",
        "thumbs.db",
        "desktop.ini"
    ]

    private static let noiseExtensions: Set<String> = [
        "tmp", "temp", "swp", "swo", "swx", "part", "crdownload", "download", "bak"
    ]

    private static let ignoredPathSegments: Set<String> = [
        ".git",
        "node_modules",
        ".build",
        "deriveddata",
        "__pycache__",
        ".cache",
        ".next",
        ".nuxt"
    ]

    /// 返回 true 表示事件属于噪音，应当过滤忽略
    public static func isNoise(path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        let lowerName = name.lowercased()

        if exactNoiseNames.contains(lowerName) {
            return true
        }

        // Office / 编辑器锁文件与临时文件
        if name.hasPrefix("~$") || name.hasPrefix(".#") || (name.hasPrefix("#") && name.hasSuffix("#")) || name.hasSuffix("~") {
            return true
        }

        // 隐藏元数据文件（如 macOS ._AppleDouble 资源叉文件）
        if name.hasPrefix("._") {
            return true
        }

        let ext = url.pathExtension.lowercased()
        if noiseExtensions.contains(ext) {
            return true
        }

        // 忽略缓存与版本库内部噪音路径
        for component in url.pathComponents {
            if ignoredPathSegments.contains(component.lowercased()) {
                return true
            }
        }

        return false
    }

    public static func filterNoise(paths: [String]) -> [String] {
        paths.filter { !isNoise(path: $0) }
    }
}

public final class FSEventDebouncer: @unchecked Sendable {
    public let debounceInterval: TimeInterval
    private let queue = DispatchQueue(label: "com.workspacehub.fsevents.debouncer")
    private var pendingByWorkspace: [String: Set<String>] = [:]
    private var timersByWorkspace: [String: DispatchWorkItem] = [:]
    private let onEmit: @Sendable (WorkspaceChangeEvent) -> Void

    public init(
        debounceInterval: TimeInterval = 1.5,
        onEmit: @escaping @Sendable (WorkspaceChangeEvent) -> Void
    ) {
        self.debounceInterval = debounceInterval
        self.onEmit = onEmit
    }

    public func receive(changedPaths: [String], trackedWorkspaces: [String]) {
        let validPaths = FSEventNoiseFilter.filterNoise(paths: changedPaths)
        guard !validPaths.isEmpty else { return }

        let normalizedWorkspaces = trackedWorkspaces.map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        }

        queue.async { [weak self] in
            guard let self else { return }
            var touchedWorkspaces = Set<String>()

            for rawPath in validPaths {
                let stdPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                for wsPath in normalizedWorkspaces {
                    if stdPath == wsPath || stdPath.hasPrefix(wsPath + "/") {
                        self.pendingByWorkspace[wsPath, default: []].insert(stdPath)
                        touchedWorkspaces.insert(wsPath)
                    }
                }
            }

            for wsPath in touchedWorkspaces {
                self.timersByWorkspace[wsPath]?.cancel()
                let workItem = DispatchWorkItem { [weak self] in
                    self?.flushLocked(workspacePath: wsPath)
                }
                self.timersByWorkspace[wsPath] = workItem
                self.queue.asyncAfter(deadline: .now() + self.debounceInterval, execute: workItem)
            }
        }
    }

    public func cancelAll() {
        queue.async { [weak self] in
            guard let self else { return }
            for (_, item) in self.timersByWorkspace {
                item.cancel()
            }
            self.timersByWorkspace.removeAll()
            self.pendingByWorkspace.removeAll()
        }
    }

    private func flushLocked(workspacePath: String) {
        timersByWorkspace.removeValue(forKey: workspacePath)
        guard let rawSet = pendingByWorkspace.removeValue(forKey: workspacePath), !rawSet.isEmpty else {
            return
        }

        let sortedPaths = rawSet.sorted()
        let relativeNames = sortedPaths.map { path -> String in
            if path == workspacePath {
                return URL(fileURLWithPath: workspacePath).lastPathComponent
            }
            let prefix = workspacePath + "/"
            if path.hasPrefix(prefix) {
                return String(path.dropFirst(prefix.count))
            }
            return URL(fileURLWithPath: path).lastPathComponent
        }

        let summary: String
        if relativeNames.count == 1, let first = relativeNames.first {
            summary = "\(first) 发生变动"
        } else if let first = relativeNames.first {
            summary = "\(first) 等 \(relativeNames.count) 项发生变动"
        } else {
            summary = "检测到目录变动"
        }

        let event = WorkspaceChangeEvent(
            workspacePath: workspacePath,
            summary: summary,
            changedPaths: sortedPaths,
            detectedAt: Date()
        )
        onEmit(event)
    }
}

public final class FSEventWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let stateLock = NSLock()
    private let callbackQueue = DispatchQueue(label: "com.workspacehub.fsevents.stream")
    private var trackedPaths: [String] = []
    private let debouncer: FSEventDebouncer

    public init(
        debounceInterval: TimeInterval = 1.5,
        onEvent: @escaping @Sendable (WorkspaceChangeEvent) -> Void
    ) {
        self.debouncer = FSEventDebouncer(debounceInterval: debounceInterval, onEmit: onEvent)
    }

    deinit {
        stop()
    }

    private func currentTrackedPathsSnapshot() -> [String] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return trackedPaths
    }

    public func updateWatchedWorkspaces(_ paths: [String]) {
        let uniqueSorted = Array(Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })).sorted()

        stateLock.lock()
        if uniqueSorted == trackedPaths && stream != nil {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        stop()

        stateLock.lock()
        trackedPaths = uniqueSorted
        stateLock.unlock()

        guard !uniqueSorted.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer
        )

        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, clientCallBackInfo, numEvents, eventPaths, _, _ in
                guard let info = clientCallBackInfo else { return }
                let watcher = Unmanaged<FSEventWatcher>.fromOpaque(info).takeUnretainedValue()
                let pathsArray = unsafeBitCast(eventPaths, to: NSArray.self)
                var paths: [String] = []
                paths.reserveCapacity(numEvents)
                for idx in 0..<numEvents {
                    if idx < pathsArray.count, let path = pathsArray[idx] as? String {
                        paths.append(path)
                    }
                }
                let snapshot = watcher.currentTrackedPathsSnapshot()
                watcher.debouncer.receive(changedPaths: paths, trackedWorkspaces: snapshot)
            },
            &context,
            uniqueSorted as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(newStream, callbackQueue)
        FSEventStreamStart(newStream)

        stateLock.lock()
        self.stream = newStream
        stateLock.unlock()
    }

    public func stop() {
        debouncer.cancelAll()
        stateLock.lock()
        let activeStream = self.stream
        self.stream = nil
        stateLock.unlock()

        if let activeStream {
            FSEventStreamStop(activeStream)
            FSEventStreamInvalidate(activeStream)
            FSEventStreamRelease(activeStream)
        }
    }
}
