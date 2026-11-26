import Foundation

// MARK: - 扫描根目录

public enum ScanRootMode: String, Codable, CaseIterable, Sendable, Equatable {
    case subdirectories = "subdirectories"
    case selfDirectory = "self_directory"

    public var displayName: String {
        switch self {
        case .subdirectories: return "子目录模式"
        case .selfDirectory: return "自身模式"
        }
    }

    public var shortDescription: String {
        switch self {
        case .subdirectories: return "将一级子目录分别索引为独立工作区"
        case .selfDirectory: return "将当前目录整体索引为单个工作区"
        }
    }
}

public struct ScanRoot: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let path: String
    public var mode: ScanRootMode
    public var bookmarkData: Data?
    public var isEnabled: Bool
    public var addedAt: Date
    public var bookmarkStale: Bool

    public init(
        id: UUID = UUID(),
        path: String,
        mode: ScanRootMode = .subdirectories,
        bookmarkData: Data? = nil,
        isEnabled: Bool = true,
        addedAt: Date = Date(),
        bookmarkStale: Bool = false
    ) {
        self.id = id
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.mode = mode
        self.bookmarkData = bookmarkData
        self.isEnabled = isEnabled
        self.addedAt = addedAt
        self.bookmarkStale = bookmarkStale
    }

    public var displayName: String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty ? path : name
    }
}

// MARK: - Agent 来源与分类

public enum AgentSource: String, Codable, CaseIterable, Sendable, Equatable {
    case workBuddy = "workbuddy"
    case codex = "codex"
    case qoder = "qoder"
    case other = "other"

    public var displayName: String {
        switch self {
        case .workBuddy: return "WorkBuddy"
        case .codex: return "Codex"
        case .qoder: return "Qoder"
        case .other: return "其他来源"
        }
    }

    public var symbolName: String {
        switch self {
        case .workBuddy: return "sparkles.rectangle.stack"
        case .codex: return "terminal"
        case .qoder: return "cube.transparent"
        case .other: return "folder"
        }
    }
}

public enum WorkspaceCategory: String, Codable, CaseIterable, Sendable, Equatable {
    case documents = "documents"
    case imagesAndDesign = "images_design"
    case code = "code"
    case video = "video"
    case threeD = "three_d"
    case mixed = "mixed"
    case empty = "empty"

    public var displayName: String {
        switch self {
        case .documents: return "文档"
        case .imagesAndDesign: return "图片与设计"
        case .code: return "代码项目"
        case .video: return "视频"
        case .threeD: return "3D"
        case .mixed: return "混合项目"
        case .empty: return "空目录"
        }
    }

    public var symbolName: String {
        switch self {
        case .documents: return "doc.text"
        case .imagesAndDesign: return "photo.on.rectangle"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .video: return "film"
        case .threeD: return "cube"
        case .mixed: return "square.grid.2x2"
        case .empty: return "folder"
        }
    }
}

public enum ProgressStatus: String, Codable, CaseIterable, Sendable, Equatable {
    case none = "none"
    case inProgress = "in_progress"
    case pendingReview = "pending_review"
    case completed = "completed"

    public var displayName: String {
        switch self {
        case .none: return "无状态"
        case .inProgress: return "进行中"
        case .pendingReview: return "待验收"
        case .completed: return "已完成"
        }
    }
}

// MARK: - 工作区核心记录

public struct WorkspaceRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public var name: String
    public var rootPath: String
    public var agentSource: AgentSource
    public var category: WorkspaceCategory
    public var fileCount: Int
    public var deliverableCount: Int
    public var topLevelFiles: [String]
    public var createdAt: Date?
    public var modifiedAt: Date?
    public var lastScannedAt: Date
    public var lastAccessedAt: Date?

    // 本地工作流元数据（跨扫描保留）
    public var alias: String?
    public var progressStatus: ProgressStatus
    public var note: String?
    public var isTracked: Bool
    public var hasUnreadChanges: Bool
    public var lastChangeAt: Date?

    public init(
        path: String,
        name: String,
        rootPath: String,
        agentSource: AgentSource,
        category: WorkspaceCategory,
        fileCount: Int,
        deliverableCount: Int,
        topLevelFiles: [String],
        createdAt: Date?,
        modifiedAt: Date?,
        lastScannedAt: Date = Date(),
        lastAccessedAt: Date? = nil,
        alias: String? = nil,
        progressStatus: ProgressStatus = .none,
        note: String? = nil,
        isTracked: Bool = false,
        hasUnreadChanges: Bool = false,
        lastChangeAt: Date? = nil
    ) {
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.name = name
        self.rootPath = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        self.agentSource = agentSource
        self.category = category
        self.fileCount = fileCount
        self.deliverableCount = deliverableCount
        self.topLevelFiles = topLevelFiles
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.lastScannedAt = lastScannedAt
        self.lastAccessedAt = lastAccessedAt
        self.alias = alias
        self.progressStatus = progressStatus
        self.note = note
        self.isTracked = isTracked
        self.hasUnreadChanges = hasUnreadChanges
        self.lastChangeAt = lastChangeAt
    }

    public var displayTitle: String {
        if let alias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
            return alias
        }
        return name
    }
}

// MARK: - 交付成品

public enum DeliverableKind: String, Codable, CaseIterable, Sendable, Equatable {
    case video = "video"
    case document = "document"
    case web = "web"
    case other = "other"

    public var displayName: String {
        switch self {
        case .video: return "视频"
        case .document: return "文档"
        case .web: return "网页"
        case .other: return "其他"
        }
    }

    public var symbolName: String {
        switch self {
        case .video: return "film"
        case .document: return "doc.richtext"
        case .web: return "globe"
        case .other: return "shippingbox"
        }
    }
}

public struct DeliverableArtifact: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let workspacePath: String
    public let name: String
    public let fileExtension: String
    public let kind: DeliverableKind
    public let sizeBytes: Int64
    public let modifiedAt: Date?

    public init(
        path: String,
        workspacePath: String,
        name: String,
        fileExtension: String,
        kind: DeliverableKind,
        sizeBytes: Int64,
        modifiedAt: Date?
    ) {
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.workspacePath = URL(fileURLWithPath: workspacePath).standardizedFileURL.path
        self.name = name
        self.fileExtension = fileExtension.lowercased()
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
    }
}

// MARK: - 变动追踪

public struct WorkspaceChangeEvent: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let workspacePath: String
    public let summary: String
    public let changedPaths: [String]
    public let detectedAt: Date

    public init(
        id: UUID = UUID(),
        workspacePath: String,
        summary: String,
        changedPaths: [String],
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.workspacePath = URL(fileURLWithPath: workspacePath).standardizedFileURL.path
        self.summary = summary
        self.changedPaths = changedPaths
        self.detectedAt = detectedAt
    }
}

// MARK: - 排除规则与设置

public enum ExclusionKind: String, Codable, CaseIterable, Sendable, Equatable {
    case directoryName = "directory_name"
    case absolutePath = "absolute_path"

    public var displayName: String {
        switch self {
        case .directoryName: return "目录名"
        case .absolutePath: return "绝对路径"
        }
    }
}

public struct ExclusionRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var pattern: String
    public var kind: ExclusionKind

    public init(id: UUID = UUID(), pattern: String, kind: ExclusionKind) {
        self.id = id
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kind = kind
    }
}

public enum DoubleClickBehavior: String, Codable, CaseIterable, Sendable, Equatable {
    case openInApp = "open_in_app"
    case previewFirstDeliverable = "preview_first_deliverable"
    case openInFinder = "open_in_finder"

    public var displayName: String {
        switch self {
        case .openInApp: return "在应用内浏览文件"
        case .previewFirstDeliverable: return "预览第一个成品文件"
        case .openInFinder: return "在 Finder 中打开"
        }
    }
}

public enum SidebarSectionKind: String, Codable, CaseIterable, Hashable, Sendable {
    case main = "main"
    case roots = "roots"
    case categories = "categories"
    case sources = "sources"

    public var displayName: String {
        switch self {
        case .main: return "工作区"
        case .roots: return "扫描目录"
        case .categories: return "类型归类"
        case .sources: return "Agent 来源"
        }
    }
}

public struct SidebarCustomization: Codable, Equatable, Sendable {
    public var sectionOrder: [SidebarSectionKind]
    public var hiddenSections: Set<SidebarSectionKind>
    public var collapsedSections: Set<SidebarSectionKind>
    public var hiddenCategories: Set<WorkspaceCategory>
    public var hiddenSources: Set<AgentSource>

    public static let `default` = SidebarCustomization(
        sectionOrder: SidebarSectionKind.allCases,
        hiddenSections: [],
        collapsedSections: [],
        hiddenCategories: [],
        hiddenSources: []
    )

    public init(
        sectionOrder: [SidebarSectionKind] = SidebarSectionKind.allCases,
        hiddenSections: Set<SidebarSectionKind> = [],
        collapsedSections: Set<SidebarSectionKind> = [],
        hiddenCategories: Set<WorkspaceCategory> = [],
        hiddenSources: Set<AgentSource> = []
    ) {
        var normalizedOrder: [SidebarSectionKind] = []
        for item in sectionOrder where !normalizedOrder.contains(item) {
            normalizedOrder.append(item)
        }
        for item in SidebarSectionKind.allCases where !normalizedOrder.contains(item) {
            normalizedOrder.append(item)
        }
        self.sectionOrder = normalizedOrder
        self.hiddenSections = hiddenSections
        self.collapsedSections = collapsedSections
        self.hiddenCategories = hiddenCategories
        self.hiddenSources = hiddenSources
    }

    private enum CodingKeys: String, CodingKey {
        case sectionOrder, hiddenSections, collapsedSections, hiddenCategories, hiddenSources
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let order = try container.decodeIfPresent([SidebarSectionKind].self, forKey: .sectionOrder) ?? SidebarSectionKind.allCases
        let hiddenSec = try container.decodeIfPresent(Set<SidebarSectionKind>.self, forKey: .hiddenSections) ?? []
        let collapsedSec = try container.decodeIfPresent(Set<SidebarSectionKind>.self, forKey: .collapsedSections) ?? []
        let hiddenCat = try container.decodeIfPresent(Set<WorkspaceCategory>.self, forKey: .hiddenCategories) ?? []
        let hiddenSrc = try container.decodeIfPresent(Set<AgentSource>.self, forKey: .hiddenSources) ?? []
        self.init(
            sectionOrder: order,
            hiddenSections: hiddenSec,
            collapsedSections: collapsedSec,
            hiddenCategories: hiddenCat,
            hiddenSources: hiddenSrc
        )
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var doubleClickBehavior: DoubleClickBehavior
    public var uiScale: Double
    public var skipDefaultCaches: Bool
    public var sidebarWidth: Double
    public var sidebarConfig: SidebarCustomization

    public static let `default` = AppSettings(
        doubleClickBehavior: .openInApp,
        uiScale: 1.0,
        skipDefaultCaches: true,
        sidebarWidth: 232,
        sidebarConfig: .default
    )

    public init(
        doubleClickBehavior: DoubleClickBehavior = .openInApp,
        uiScale: Double = 1.0,
        skipDefaultCaches: Bool = true,
        sidebarWidth: Double = 232,
        sidebarConfig: SidebarCustomization = .default
    ) {
        self.doubleClickBehavior = doubleClickBehavior
        self.uiScale = min(max(uiScale, 0.8), 1.4)
        self.skipDefaultCaches = skipDefaultCaches
        self.sidebarWidth = min(max(sidebarWidth, 190), 340)
        self.sidebarConfig = sidebarConfig
    }

    private enum CodingKeys: String, CodingKey {
        case doubleClickBehavior, uiScale, skipDefaultCaches, sidebarWidth, sidebarConfig
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let doubleClick = try container.decodeIfPresent(DoubleClickBehavior.self, forKey: .doubleClickBehavior) ?? .openInApp
        let scale = try container.decodeIfPresent(Double.self, forKey: .uiScale) ?? 1.0
        let skipCaches = try container.decodeIfPresent(Bool.self, forKey: .skipDefaultCaches) ?? true
        let width = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 232
        let config = try container.decodeIfPresent(SidebarCustomization.self, forKey: .sidebarConfig) ?? .default
        self.init(
            doubleClickBehavior: doubleClick,
            uiScale: scale,
            skipDefaultCaches: skipCaches,
            sidebarWidth: width,
            sidebarConfig: config
        )
    }
}

// MARK: - TCC 权限受限路径与扫描结果

public struct TCCRestrictedPath: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let reason: String
    public let detectedAt: Date

    public init(path: String, reason: String, detectedAt: Date = Date()) {
        self.path = URL(fileURLWithPath: path).standardizedFileURL.path
        self.reason = reason
        self.detectedAt = detectedAt
    }
}

public struct ScanProgressSnapshot: Equatable, Sendable {
    public var isScanning: Bool
    public var scannedRootCount: Int
    public var totalRootCount: Int
    public var discoveredWorkspaceCount: Int
    public var currentPath: String

    public static let idle = ScanProgressSnapshot(
        isScanning: false,
        scannedRootCount: 0,
        totalRootCount: 0,
        discoveredWorkspaceCount: 0,
        currentPath: ""
    )

    public init(
        isScanning: Bool,
        scannedRootCount: Int,
        totalRootCount: Int,
        discoveredWorkspaceCount: Int,
        currentPath: String
    ) {
        self.isScanning = isScanning
        self.scannedRootCount = scannedRootCount
        self.totalRootCount = totalRootCount
        self.discoveredWorkspaceCount = discoveredWorkspaceCount
        self.currentPath = currentPath
    }
}

public struct ScanResult: Equatable, Sendable {
    public let effectiveRoots: [ScanRoot]
    public let deduplicatedRootPaths: [String]
    public let workspaces: [WorkspaceRecord]
    public let deliverables: [DeliverableArtifact]
    public let restrictedPaths: [TCCRestrictedPath]
    public let completedAt: Date

    public init(
        effectiveRoots: [ScanRoot],
        deduplicatedRootPaths: [String],
        workspaces: [WorkspaceRecord],
        deliverables: [DeliverableArtifact],
        restrictedPaths: [TCCRestrictedPath],
        completedAt: Date = Date()
    ) {
        self.effectiveRoots = effectiveRoots
        self.deduplicatedRootPaths = deduplicatedRootPaths
        self.workspaces = workspaces
        self.deliverables = deliverables
        self.restrictedPaths = restrictedPaths
        self.completedAt = completedAt
    }
}

public struct WorkspaceTopEntry: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isDeliverable: Bool
    public let sizeBytes: Int64?
    public let modifiedAt: Date?

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        isPackage: Bool,
        isDeliverable: Bool,
        sizeBytes: Int64?,
        modifiedAt: Date?
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isDeliverable = isDeliverable
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
    }
}
