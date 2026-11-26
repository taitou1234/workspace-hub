import Foundation

public enum SidebarDestination: Hashable, Sendable {
    case allWorkspaces
    case recentWorkspaces
    case trackedWorkspaces
    case deliverables
    case root(String)
    case category(WorkspaceCategory)
    case source(AgentSource)

    public var title: String {
        switch self {
        case .allWorkspaces: return "全部工作区"
        case .recentWorkspaces: return "最近"
        case .trackedWorkspaces: return "追踪中"
        case .deliverables: return "成品文件"
        case .root(let path):
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name.isEmpty ? path : name
        case .category(let cat): return cat.displayName
        case .source(let src): return src.displayName
        }
    }
}

public enum WorkspaceSortOption: String, CaseIterable, Sendable, Equatable {
    case modifiedDesc = "modified_desc"
    case accessedDesc = "accessed_desc"
    case createdDesc = "created_desc"
    case nameAsc = "name_asc"
    case deliverableCountDesc = "deliverable_desc"

    public var displayName: String {
        switch self {
        case .modifiedDesc: return "按最近修改"
        case .accessedDesc: return "按最近访问"
        case .createdDesc: return "按创建时间"
        case .nameAsc: return "按名称排序"
        case .deliverableCountDesc: return "按成品数量"
        }
    }
}

public struct WorkspaceFilterCriteria: Equatable, Sendable {
    public var sources: Set<AgentSource> = []
    public var categories: Set<WorkspaceCategory> = []
    public var progressStatuses: Set<ProgressStatus> = []
    public var onlyTracked: Bool = false
    public var onlyWithDeliverables: Bool = false

    public init() {}

    public var activeCount: Int {
        var count = 0
        if !sources.isEmpty { count += 1 }
        if !categories.isEmpty { count += 1 }
        if !progressStatuses.isEmpty { count += 1 }
        if onlyTracked { count += 1 }
        if onlyWithDeliverables { count += 1 }
        return count
    }

    public mutating func reset() {
        sources.removeAll()
        categories.removeAll()
        progressStatuses.removeAll()
        onlyTracked = false
        onlyWithDeliverables = false
    }
}

public enum TimelineBucket: String, CaseIterable, Sendable {
    case today = "今天"
    case yesterday = "昨天"
    case lastSevenDays = "最近 7 天"
    case earlier = "更早"
    case unknownDate = "时间未知"
}

public struct WorkspaceTimelineSection: Identifiable, Equatable, Sendable {
    public var id: String { bucket.rawValue }
    public let bucket: TimelineBucket
    public let items: [WorkspaceRecord]
}

public enum WorkspaceQueryEngine {
    /// 实时搜索匹配：名称、别名、备注、路径、来源、分类、顶层文件名
    public static func matchesSearch(_ workspace: WorkspaceRecord, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        for token in tokens {
            let hitName = workspace.name.lowercased().contains(token)
            let hitAlias = workspace.alias?.lowercased().contains(token) ?? false
            let hitNote = workspace.note?.lowercased().contains(token) ?? false
            let hitPath = workspace.path.lowercased().contains(token)
            let hitSource = workspace.agentSource.displayName.lowercased().contains(token)
            let hitCategory = workspace.category.displayName.lowercased().contains(token)
            let hitTopFiles = workspace.topLevelFiles.contains { $0.lowercased().contains(token) }

            if !(hitName || hitAlias || hitNote || hitPath || hitSource || hitCategory || hitTopFiles) {
                return false
            }
        }
        return true
    }

    public static func filterAndSort(
        workspaces: [WorkspaceRecord],
        destination: SidebarDestination,
        searchQuery: String,
        filter: WorkspaceFilterCriteria,
        sort: WorkspaceSortOption,
        now: Date = Date()
    ) -> [WorkspaceRecord] {
        let filtered = workspaces.filter { ws in
            switch destination {
            case .allWorkspaces:
                break
            case .recentWorkspaces:
                let cutoff = now.addingTimeInterval(-14 * 24 * 3600)
                let recentMod = ws.modifiedAt.map { $0 >= cutoff } ?? false
                let recentAcc = ws.lastAccessedAt.map { $0 >= cutoff } ?? false
                if !(recentMod || recentAcc) { return false }
            case .trackedWorkspaces:
                if !ws.isTracked { return false }
            case .deliverables:
                break
            case .root(let rootPath):
                if ws.rootPath != rootPath { return false }
            case .category(let cat):
                if ws.category != cat { return false }
            case .source(let src):
                if ws.agentSource != src { return false }
            }

            if !filter.sources.isEmpty && !filter.sources.contains(ws.agentSource) {
                return false
            }
            if !filter.categories.isEmpty && !filter.categories.contains(ws.category) {
                return false
            }
            if !filter.progressStatuses.isEmpty && !filter.progressStatuses.contains(ws.progressStatus) {
                return false
            }
            if filter.onlyTracked && !ws.isTracked {
                return false
            }
            if filter.onlyWithDeliverables && ws.deliverableCount == 0 {
                return false
            }

            return matchesSearch(ws, query: searchQuery)
        }

        return filtered.sorted { lhs, rhs in
            // 追踪中的未读变动在「追踪中」页面优先置顶
            if destination == .trackedWorkspaces && lhs.hasUnreadChanges != rhs.hasUnreadChanges {
                return lhs.hasUnreadChanges && !rhs.hasUnreadChanges
            }

            switch sort {
            case .modifiedDesc:
                return compareOptionalDateDesc(lhs.modifiedAt, rhs.modifiedAt)
                    ?? (lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending)
            case .accessedDesc:
                return compareOptionalDateDesc(lhs.lastAccessedAt ?? lhs.modifiedAt, rhs.lastAccessedAt ?? rhs.modifiedAt)
                    ?? (lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending)
            case .createdDesc:
                return compareOptionalDateDesc(lhs.createdAt, rhs.createdAt)
                    ?? (lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending)
            case .nameAsc:
                return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
            case .deliverableCountDesc:
                if lhs.deliverableCount != rhs.deliverableCount {
                    return lhs.deliverableCount > rhs.deliverableCount
                }
                return compareOptionalDateDesc(lhs.modifiedAt, rhs.modifiedAt)
                    ?? (lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending)
            }
        }
    }

    public static func groupByTimeline(
        workspaces: [WorkspaceRecord],
        sort: WorkspaceSortOption,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [WorkspaceTimelineSection] {
        var bucketed: [TimelineBucket: [WorkspaceRecord]] = [:]
        let startOfToday = calendar.startOfDay(for: now)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let startOfSevenDays = calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday

        for ws in workspaces {
            let referenceDate: Date?
            switch sort {
            case .createdDesc:
                referenceDate = ws.createdAt
            case .accessedDesc:
                referenceDate = ws.lastAccessedAt ?? ws.modifiedAt
            default:
                referenceDate = ws.modifiedAt
            }

            let bucket: TimelineBucket
            if let date = referenceDate {
                if date >= startOfToday {
                    bucket = .today
                } else if date >= startOfYesterday {
                    bucket = .yesterday
                } else if date >= startOfSevenDays {
                    bucket = .lastSevenDays
                } else {
                    bucket = .earlier
                }
            } else {
                bucket = .unknownDate
            }
            bucketed[bucket, default: []].append(ws)
        }

        return TimelineBucket.allCases.compactMap { bucket in
            guard let items = bucketed[bucket], !items.isEmpty else { return nil }
            return WorkspaceTimelineSection(bucket: bucket, items: items)
        }
    }

    public static func filterDeliverables(
        _ deliverables: [DeliverableArtifact],
        kindFilter: DeliverableKind?,
        searchQuery: String,
        workspacesByPath: [String: WorkspaceRecord]
    ) -> [DeliverableArtifact] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return deliverables.filter { item in
            if let kindFilter, item.kind != kindFilter {
                return false
            }
            guard !trimmed.isEmpty else { return true }
            let wsTitle = workspacesByPath[item.workspacePath]?.displayTitle.lowercased() ?? ""
            return item.name.lowercased().contains(trimmed)
                || item.path.lowercased().contains(trimmed)
                || item.fileExtension.lowercased().contains(trimmed)
                || wsTitle.contains(trimmed)
        }
        .sorted { lhs, rhs in
            if let result = compareOptionalDateDesc(lhs.modifiedAt, rhs.modifiedAt) {
                return result
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func compareOptionalDateDesc(_ lhs: Date?, _ rhs: Date?) -> Bool? {
        switch (lhs, rhs) {
        case let (l?, r?):
            if l != r { return l > r }
            return nil
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return nil
        }
    }
}
