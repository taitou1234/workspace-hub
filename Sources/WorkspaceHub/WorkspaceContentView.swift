import SwiftUI
import WorkspaceHubCore

struct WorkspaceContentView: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore
    let filteredWorkspaces: [WorkspaceRecord]
    let filteredDeliverables: [DeliverableArtifact]
    let onSelectWorkspace: (String) -> Void
    let onDoubleClickWorkspace: (WorkspaceRecord) -> Void
    let onOpenWorkspaceInApp: (String, String?) -> Void
    let onNavigateBrowser: (String) -> Void
    let onExitBrowser: () -> Void
    let onLoadDirectory: (String) -> Void
    let onToggleTrack: (String) -> Void
    let onOpenInFinder: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onOpenWithDefaultApp: (String) -> Void
    let onPreviewQuickLook: (String) -> Void
    let onCopyPath: (String) -> Void
    let onSelectDeliverable: (DeliverableArtifact) -> Void
    let onAddRoot: () -> Void
    let onResetFilters: () -> Void

    @Namespace private var deliverableFilterNS

    var body: some View {
        Group {
            if let browsingWSPath = navigation.browsingWorkspacePath,
               let browsingWS = catalog.workspacesByPath[browsingWSPath] {
                WorkspaceBrowserView(
                    catalog: catalog,
                    navigation: navigation,
                    workspace: browsingWS,
                    currentDirectoryPath: navigation.browsingDirectoryPath ?? browsingWS.path,
                    onNavigate: onNavigateBrowser,
                    onExit: onExitBrowser,
                    onLoadDirectory: onLoadDirectory,
                    onPreviewQuickLook: onPreviewQuickLook,
                    onOpenInFinder: onOpenInFinder,
                    onRevealInFinder: onRevealInFinder,
                    onOpenWithDefaultApp: onOpenWithDefaultApp,
                    onCopyPath: onCopyPath
                )
            } else if catalog.roots.isEmpty && catalog.workspaces.isEmpty {
                emptyNoRootsView
            } else if navigation.destination == .deliverables {
                deliverablesView
            } else if filteredWorkspaces.isEmpty {
                emptyFilteredView
            } else {
                workspacesCollectionView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HubTheme.contentBackground)
    }

    // MARK: - 工作区集合（时间线分组 + 双视图 + 无切页重动画）

    @ViewBuilder
    private var workspacesCollectionView: some View {
        ScrollView {
            if shouldGroupByTimeline {
                let sections = WorkspaceQueryEngine.groupByTimeline(
                    workspaces: filteredWorkspaces,
                    sort: navigation.sortOption
                )
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(section.bucket.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(HubTheme.textSecondary)
                                Text("\(section.items.count)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(HubTheme.textTertiary)
                                    .monospacedDigit()
                                Spacer()
                            }

                            itemsContainer(for: section.items)
                        }
                    }
                }
                .padding(18)
            } else {
                itemsContainer(for: filteredWorkspaces)
                    .padding(18)
            }
        }
    }

    private var shouldGroupByTimeline: Bool {
        switch navigation.sortOption {
        case .modifiedDesc, .accessedDesc, .createdDesc:
            return true
        case .nameAsc, .deliverableCountDesc:
            return false
        }
    }

    @ViewBuilder
    private func itemsContainer(for items: [WorkspaceRecord]) -> some View {
        if navigation.viewMode == .cards {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 264, maximum: 360), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(items) { ws in
                    WorkspaceCardView(
                        workspace: ws,
                        isSelected: navigation.selectedWorkspacePath == ws.path,
                        onSelect: { onSelectWorkspace(ws.path) },
                        onDoubleClick: { onDoubleClickWorkspace(ws) },
                        onToggleTrack: { onToggleTrack(ws.path) },
                        onOpenInApp: { onOpenWorkspaceInApp(ws.path, nil) },
                        onOpenInFinder: { onOpenInFinder(ws.path) },
                        onOpenWithDefaultApp: { onOpenWithDefaultApp(ws.path) },
                        onPreviewQuickLook: {
                            if let firstDeliv = catalog.deliverablesByWorkspace[ws.path]?.first {
                                onPreviewQuickLook(firstDeliv.path)
                            } else {
                                onPreviewQuickLook(ws.path)
                            }
                        },
                        onCopyPath: { onCopyPath(ws.path) }
                    )
                    .equatable()
                }
            }
        } else {
            LazyVStack(spacing: 6) {
                ForEach(items) { ws in
                    WorkspaceListRowView(
                        workspace: ws,
                        isSelected: navigation.selectedWorkspacePath == ws.path,
                        onSelect: { onSelectWorkspace(ws.path) },
                        onDoubleClick: { onDoubleClickWorkspace(ws) },
                        onToggleTrack: { onToggleTrack(ws.path) },
                        onOpenInApp: { onOpenWorkspaceInApp(ws.path, nil) },
                        onOpenInFinder: { onOpenInFinder(ws.path) },
                        onOpenWithDefaultApp: { onOpenWithDefaultApp(ws.path) },
                        onPreviewQuickLook: {
                            if let firstDeliv = catalog.deliverablesByWorkspace[ws.path]?.first {
                                onPreviewQuickLook(firstDeliv.path)
                            } else {
                                onPreviewQuickLook(ws.path)
                            }
                        },
                        onCopyPath: { onCopyPath(ws.path) }
                    )
                    .equatable()
                }
            }
        }
    }

    // MARK: - 成品文件跨项目汇总页

    private var deliverablesView: some View {
        VStack(spacing: 0) {
            // 成品类型筛选条（matchedGeometryEffect 平滑滑块）
            HStack(spacing: 4) {
                ForEach(DeliverableKindFilter.allCases, id: \.self) { filter in
                    let active = navigation.deliverableKindFilter == filter
                    Button {
                        withAnimation(HubTheme.quickSpring) {
                            navigation.deliverableKindFilter = filter
                        }
                    } label: {
                        Text(filter.displayName)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundColor(active ? HubTheme.textPrimary : HubTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background {
                                if active {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.white.opacity(0.11))
                                        .matchedGeometryEffect(id: "deliverable_filter_pill", in: deliverableFilterNS)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("仅看\(filter.displayName)成品")
                }

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(HubTheme.contentBackground)

            Rectangle()
                .fill(HubTheme.hairlineBorder)
                .frame(height: 1)

            if filteredDeliverables.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(HubTheme.textTertiary)
                    Text("没有匹配的可交付成品")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(HubTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredDeliverables) { item in
                            let wsTitle = catalog.workspacesByPath[item.workspacePath]?.displayTitle
                                ?? URL(fileURLWithPath: item.workspacePath).lastPathComponent
                            DeliverableRowView(
                                artifact: item,
                                workspaceTitle: wsTitle,
                                isSelected: navigation.selectedDeliverablePath == item.path,
                                onSelect: { onSelectDeliverable(item) },
                                onPreview: { onPreviewQuickLook(item.path) },
                                onRevealInFinder: { onRevealInFinder(item.path) },
                                onOpenWithDefaultApp: { onOpenWithDefaultApp(item.path) },
                                onCopyPath: { onCopyPath(item.path) }
                            )
                            .equatable()
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    // MARK: - 空状态

    private var emptyNoRootsView: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 34, weight: .light))
                .foregroundColor(HubTheme.textTertiary)
            Text("尚未添加任何扫描根目录")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(HubTheme.textPrimary)
            Text("Workspace Hub 采用绝对只读索引，不会修改你本地工作区中的任何文件。")
                .font(.system(size: 12.5))
                .foregroundColor(HubTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HubActionButton(
                title: "授权并添加根目录",
                systemImage: "plus",
                style: .primary,
                helpText: "选择一个本地目录作为工作区扫描根目录",
                action: onAddRoot
            )
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyFilteredView: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundColor(HubTheme.textTertiary)
            Text("没有符合条件的工作区")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(HubTheme.textPrimary)
            if !navigation.searchQuery.isEmpty || navigation.filterCriteria.activeCount > 0 {
                HubActionButton(
                    title: "清除搜索与筛选",
                    systemImage: "xmark",
                    style: .secondary,
                    helpText: "重置搜索框与筛选条件",
                    action: onResetFilters
                )
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 纯值 Equatable 工作区卡片（单卡最多 2 个标签胶囊）

struct WorkspaceCardView: View, Equatable {
    let workspace: WorkspaceRecord
    let isSelected: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onToggleTrack: () -> Void
    let onOpenInApp: () -> Void
    let onOpenInFinder: () -> Void
    let onOpenWithDefaultApp: () -> Void
    let onPreviewQuickLook: () -> Void
    let onCopyPath: () -> Void

    @State private var isHovered = false

    static func == (lhs: WorkspaceCardView, rhs: WorkspaceCardView) -> Bool {
        lhs.workspace == rhs.workspace && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 标题行 + 未读蓝点 + 钉住按钮
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: workspace.category.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected ? HubTheme.accentBlue : HubTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(workspace.displayTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(HubTheme.textPrimary)
                            .lineLimit(1)

                        if workspace.hasUnreadChanges {
                            Circle()
                                .fill(HubTheme.accentBlue)
                                .frame(width: 6.5, height: 6.5)
                                .help("追踪中的工作区有新变动")
                        }
                    }

                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if workspace.isTracked || isHovered {
                    HubIconButton(
                        systemImage: workspace.isTracked ? "pin.fill" : "pin",
                        isActive: workspace.isTracked,
                        size: 24,
                        iconSize: 11,
                        helpText: workspace.isTracked ? "取消追踪" : "钉住并开启实时追踪",
                        action: onToggleTrack
                    )
                }
            }

            // 严格克制：单张卡片最多 2 个标签胶囊
            HStack(spacing: 6) {
                TagPill(
                    text: workspace.agentSource.displayName,
                    color: HubTheme.textSecondary,
                    background: Color.white.opacity(0.07)
                )

                if workspace.progressStatus != .none {
                    TagPill(
                        text: workspace.progressStatus.displayName,
                        color: HubFormatters.statusColor(workspace.progressStatus),
                        background: HubFormatters.statusColor(workspace.progressStatus).opacity(0.14)
                    )
                } else {
                    TagPill(
                        text: workspace.category.displayName,
                        color: HubTheme.textSecondary,
                        background: Color.white.opacity(0.06)
                    )
                }

                Spacer()
            }

            // 底部数值栏（等宽数字）
            HStack(spacing: 10) {
                Text("\(workspace.fileCount) 文件")
                    .monospacedDigit()
                if workspace.deliverableCount > 0 {
                    Text("\(workspace.deliverableCount) 成品")
                        .foregroundColor(HubTheme.accentBlue.opacity(0.9))
                        .monospacedDigit()
                }
                Spacer()
                Text(HubFormatters.relativeDate(workspace.modifiedAt))
                    .monospacedDigit()
            }
            .font(.system(size: 11))
            .foregroundColor(HubTheme.textTertiary)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(borderColor, lineWidth: isSelected ? 1.2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            onSelect()
            onDoubleClick()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            workspaceContextMenu(
                isTracked: workspace.isTracked,
                onOpenInApp: onOpenInApp,
                onOpenInFinder: onOpenInFinder,
                onOpenWithDefaultApp: onOpenWithDefaultApp,
                onPreviewQuickLook: onPreviewQuickLook,
                onCopyPath: onCopyPath,
                onToggleTrack: onToggleTrack
            )
        }
    }

    private var subtitleText: String {
        if let note = workspace.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note
        }
        if workspace.alias != nil && workspace.displayTitle != workspace.name {
            return workspace.name
        }
        return workspace.path
    }

    private var backgroundColor: Color {
        if isSelected { return HubTheme.cardSelectedBackground }
        if isHovered { return HubTheme.cardHoverBackground }
        return HubTheme.cardBackground
    }

    private var borderColor: Color {
        if isSelected { return HubTheme.selectedBorder }
        if isHovered { return HubTheme.strongBorder }
        return HubTheme.hairlineBorder
    }
}

// MARK: - 纯值 Equatable 列表行

struct WorkspaceListRowView: View, Equatable {
    let workspace: WorkspaceRecord
    let isSelected: Bool
    let onSelect: () -> Void
    let onDoubleClick: () -> Void
    let onToggleTrack: () -> Void
    let onOpenInApp: () -> Void
    let onOpenInFinder: () -> Void
    let onOpenWithDefaultApp: () -> Void
    let onPreviewQuickLook: () -> Void
    let onCopyPath: () -> Void

    @State private var isHovered = false

    static func == (lhs: WorkspaceListRowView, rhs: WorkspaceListRowView) -> Bool {
        lhs.workspace == rhs.workspace && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: workspace.category.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isSelected ? HubTheme.accentBlue : HubTheme.textSecondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(workspace.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(HubTheme.textPrimary)
                        .lineLimit(1)

                    if workspace.hasUnreadChanges {
                        Circle()
                            .fill(HubTheme.accentBlue)
                            .frame(width: 6, height: 6)
                    }
                }

                Text(workspace.note ?? workspace.path)
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            TagPill(
                text: workspace.agentSource.displayName,
                color: HubTheme.textSecondary,
                background: Color.white.opacity(0.06)
            )

            if workspace.progressStatus != .none {
                TagPill(
                    text: workspace.progressStatus.displayName,
                    color: HubFormatters.statusColor(workspace.progressStatus),
                    background: HubFormatters.statusColor(workspace.progressStatus).opacity(0.14)
                )
            }

            Text("\(workspace.fileCount) 文件")
                .font(.system(size: 11))
                .foregroundColor(HubTheme.textTertiary)
                .frame(width: 58, alignment: .trailing)
                .monospacedDigit()

            Text("\(workspace.deliverableCount) 成品")
                .font(.system(size: 11))
                .foregroundColor(workspace.deliverableCount > 0 ? HubTheme.accentBlue : HubTheme.textTertiary)
                .frame(width: 54, alignment: .trailing)
                .monospacedDigit()

            Text(HubFormatters.relativeDate(workspace.modifiedAt))
                .font(.system(size: 11))
                .foregroundColor(HubTheme.textTertiary)
                .frame(width: 78, alignment: .trailing)
                .monospacedDigit()

            HubIconButton(
                systemImage: workspace.isTracked ? "pin.fill" : "pin",
                isActive: workspace.isTracked,
                size: 24,
                iconSize: 11,
                helpText: workspace.isTracked ? "取消追踪" : "开启追踪",
                action: onToggleTrack
            )
            .opacity(workspace.isTracked || isHovered ? 1 : 0.25)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? HubTheme.cardSelectedBackground : (isHovered ? HubTheme.cardHoverBackground : HubTheme.cardBackground.opacity(0.72)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? HubTheme.selectedBorder : HubTheme.hairlineBorder, lineWidth: isSelected ? 1.1 : 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            onSelect()
            onDoubleClick()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            workspaceContextMenu(
                isTracked: workspace.isTracked,
                onOpenInApp: onOpenInApp,
                onOpenInFinder: onOpenInFinder,
                onOpenWithDefaultApp: onOpenWithDefaultApp,
                onPreviewQuickLook: onPreviewQuickLook,
                onCopyPath: onCopyPath,
                onToggleTrack: onToggleTrack
            )
        }
    }
}

// MARK: - 成品文件行

struct DeliverableRowView: View, Equatable {
    let artifact: DeliverableArtifact
    let workspaceTitle: String
    let isSelected: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onRevealInFinder: () -> Void
    let onOpenWithDefaultApp: () -> Void
    let onCopyPath: () -> Void

    @State private var isHovered = false

    static func == (lhs: DeliverableRowView, rhs: DeliverableRowView) -> Bool {
        lhs.artifact == rhs.artifact && lhs.workspaceTitle == rhs.workspaceTitle && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: artifact.kind.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isSelected ? HubTheme.accentBlue : HubTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(HubTheme.textPrimary)
                    .lineLimit(1)

                Text("\(workspaceTitle) · \(artifact.path)")
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            TagPill(text: artifact.fileExtension.uppercased())

            Text(HubFormatters.fileSize(artifact.sizeBytes))
                .font(.system(size: 11))
                .foregroundColor(HubTheme.textSecondary)
                .frame(width: 68, alignment: .trailing)
                .monospacedDigit()

            Text(HubFormatters.relativeDate(artifact.modifiedAt))
                .font(.system(size: 11))
                .foregroundColor(HubTheme.textTertiary)
                .frame(width: 78, alignment: .trailing)
                .monospacedDigit()

            HStack(spacing: 4) {
                HubIconButton(systemImage: "eye", size: 24, iconSize: 11.5, helpText: "Quick Look 预览 (空格)", action: onPreview)
                HubIconButton(systemImage: "folder", size: 24, iconSize: 11.5, helpText: "在 Finder 中显示", action: onRevealInFinder)
            }
            .opacity(isHovered || isSelected ? 1 : 0.4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? HubTheme.cardSelectedBackground : (isHovered ? HubTheme.cardHoverBackground : HubTheme.cardBackground.opacity(0.75)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? HubTheme.selectedBorder : HubTheme.hairlineBorder, lineWidth: isSelected ? 1.1 : 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            onSelect()
            onPreview()
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            Button("Quick Look 预览", action: onPreview)
            Button("在 Finder 中显示", action: onRevealInFinder)
            Button("使用默认应用打开", action: onOpenWithDefaultApp)
            Divider()
            Button("复制路径", action: onCopyPath)
        }
    }
}

@ViewBuilder
private func workspaceContextMenu(
    isTracked: Bool,
    onOpenInApp: @escaping () -> Void,
    onOpenInFinder: @escaping () -> Void,
    onOpenWithDefaultApp: @escaping () -> Void,
    onPreviewQuickLook: @escaping () -> Void,
    onCopyPath: @escaping () -> Void,
    onToggleTrack: @escaping () -> Void
) -> some View {
    Button("在应用内浏览文件", action: onOpenInApp)
    Button("Quick Look 预览", action: onPreviewQuickLook)
    Divider()
    Button("在 Finder 中打开", action: onOpenInFinder)
    Button("使用默认应用打开", action: onOpenWithDefaultApp)
    Divider()
    Button(isTracked ? "取消追踪" : "钉住开启追踪", action: onToggleTrack)
    Button("复制路径", action: onCopyPath)
}

// MARK: - 主区域混合文件浏览器（面包屑下钻 + 树形展开）

private struct WorkspaceBrowserView: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore
    let workspace: WorkspaceRecord
    let currentDirectoryPath: String
    let onNavigate: (String) -> Void
    let onExit: () -> Void
    let onLoadDirectory: (String) -> Void
    let onPreviewQuickLook: (String) -> Void
    let onOpenInFinder: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onOpenWithDefaultApp: (String) -> Void
    let onCopyPath: (String) -> Void

    @State private var expandedDirectories: Set<String> = []

    private var stdCurrentDir: String {
        URL(fileURLWithPath: currentDirectoryPath).standardizedFileURL.path
    }

    private var breadcrumbs: [(title: String, path: String)] {
        let stdRoot = URL(fileURLWithPath: workspace.path).standardizedFileURL.path
        var crumbs: [(title: String, path: String)] = [(workspace.displayTitle, stdRoot)]
        guard stdCurrentDir != stdRoot, stdCurrentDir.hasPrefix(stdRoot + "/") else {
            return crumbs
        }
        let relative = String(stdCurrentDir.dropFirst(stdRoot.count + 1))
        let parts = relative.split(separator: "/").map(String.init)
        var acc = stdRoot
        for part in parts {
            acc = (acc as NSString).appendingPathComponent(part)
            crumbs.append((part, acc))
        }
        return crumbs
    }

    var body: some View {
        let isLoading = catalog.loadingTopEntriesPaths.contains(stdCurrentDir)
        let loadError = catalog.directoryLoadErrors[stdCurrentDir]
        let entries = catalog.topEntriesCache[stdCurrentDir] ?? []

        VStack(spacing: 0) {
            // 面包屑导航条
            HStack(spacing: 8) {
                HubActionButton(
                    title: "返回",
                    systemImage: "chevron.left",
                    style: .secondary,
                    helpText: "返回工作区列表 (Esc / ⌘[)",
                    action: onExit
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(breadcrumbs.enumerated()), id: \.element.path) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(HubTheme.textTertiary)
                            }
                            let isLast = idx == breadcrumbs.count - 1
                            Button {
                                if !isLast {
                                    onNavigate(crumb.path)
                                    onLoadDirectory(crumb.path)
                                }
                            } label: {
                                Text(crumb.title)
                                    .font(.system(size: 12.5, weight: isLast ? .semibold : .regular))
                                    .foregroundColor(isLast ? HubTheme.textPrimary : HubTheme.textSecondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .hubHoverSurface(cornerRadius: 5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                HubActionButton(
                    title: "在 Finder 中打开",
                    systemImage: "folder",
                    style: .secondary,
                    helpText: "在系统访达中打开当前目录"
                ) {
                    onOpenInFinder(stdCurrentDir)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(HubTheme.contentBackground)

            Rectangle().fill(HubTheme.hairlineBorder).frame(height: 1)

            if isLoading && entries.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("正在只读加载目录内容...")
                        .font(.system(size: 12))
                        .foregroundColor(HubTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let loadError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 26, weight: .light))
                        .foregroundColor(HubTheme.warningAmber)
                    Text("无法读取目录：\(loadError)")
                        .font(.system(size: 13))
                        .foregroundColor(HubTheme.textPrimary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    HubActionButton(title: "重试", systemImage: "arrow.clockwise", style: .secondary, helpText: "重新读取目录") {
                        onLoadDirectory(stdCurrentDir)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(HubTheme.textTertiary)
                    Text("当前目录没有可见文件")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(HubTheme.textPrimary)
                    Text("隐藏文件与构建缓存目录（如 node_modules、.git）已自动过滤。")
                        .font(.system(size: 12))
                        .foregroundColor(HubTheme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(entries) { entry in
                            BrowserTreeEntryNode(
                                catalog: catalog,
                                navigation: navigation,
                                entry: entry,
                                depth: 0,
                                expandedDirectories: $expandedDirectories,
                                onDrillDown: { dirPath in
                                    onNavigate(dirPath)
                                    onLoadDirectory(dirPath)
                                },
                                onLoadDirectory: onLoadDirectory,
                                onPreviewQuickLook: onPreviewQuickLook,
                                onOpenInFinder: onOpenInFinder,
                                onRevealInFinder: onRevealInFinder,
                                onOpenWithDefaultApp: onOpenWithDefaultApp,
                                onCopyPath: onCopyPath
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
    }
}

private struct BrowserTreeEntryNode: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore
    let entry: WorkspaceTopEntry
    let depth: Int
    @Binding var expandedDirectories: Set<String>
    let onDrillDown: (String) -> Void
    let onLoadDirectory: (String) -> Void
    let onPreviewQuickLook: (String) -> Void
    let onOpenInFinder: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onOpenWithDefaultApp: (String) -> Void
    let onCopyPath: (String) -> Void

    @State private var isHovered = false

    private var isExpanded: Bool {
        expandedDirectories.contains(entry.path)
    }

    private var isSelected: Bool {
        navigation.selectedFileEntryPath == entry.path
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                if depth > 0 {
                    Spacer()
                        .frame(width: CGFloat(depth) * 18)
                }

                if entry.isDirectory && depth < 4 {
                    Button {
                        if isExpanded {
                            expandedDirectories.remove(entry.path)
                        } else {
                            expandedDirectories.insert(entry.path)
                            onLoadDirectory(entry.path)
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(HubTheme.textTertiary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "收起子目录" : "原地展开子目录")
                } else {
                    Spacer().frame(width: 16)
                }

                Image(systemName: entry.isDirectory ? "folder.fill" : (entry.isPackage ? "shippingbox" : (entry.isDeliverable ? "doc.richtext" : "doc")))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(entry.isDirectory ? HubTheme.accentBlue.opacity(0.9) : (entry.isDeliverable ? HubTheme.accentBlue : HubTheme.textSecondary))
                    .frame(width: 18)

                Text(entry.name)
                    .font(.system(size: 12.5, weight: entry.isDirectory ? .medium : .regular))
                    .foregroundColor(HubTheme.textPrimary)
                    .lineLimit(1)

                if entry.isDeliverable {
                    TagPill(text: "成品", color: HubTheme.accentBlue, background: HubTheme.accentBlue.opacity(0.14))
                }

                Spacer(minLength: 10)

                Text(HubFormatters.fileSize(entry.sizeBytes))
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .frame(width: 70, alignment: .trailing)
                    .monospacedDigit()

                Text(HubFormatters.relativeDate(entry.modifiedAt))
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .frame(width: 78, alignment: .trailing)
                    .monospacedDigit()

                HStack(spacing: 4) {
                    if entry.isDirectory {
                        HubIconButton(systemImage: "arrow.right.circle", size: 22, iconSize: 11.5, helpText: "进入目录") {
                            onDrillDown(entry.path)
                        }
                    } else {
                        HubIconButton(systemImage: "eye", size: 22, iconSize: 11.5, helpText: "Quick Look 预览 (空格)") {
                            onPreviewQuickLook(entry.path)
                        }
                    }
                    HubIconButton(systemImage: "folder", size: 22, iconSize: 11, helpText: "在 Finder 中显示") {
                        onRevealInFinder(entry.path)
                    }
                }
                .opacity(isHovered || isSelected ? 1 : 0.35)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? HubTheme.cardSelectedBackground : (isHovered ? HubTheme.cardHoverBackground : HubTheme.cardBackground.opacity(0.65)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isSelected ? HubTheme.selectedBorder : HubTheme.hairlineBorder, lineWidth: isSelected ? 1.1 : 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering in
                withAnimation(HubTheme.hoverEase) {
                    isHovered = hovering
                }
            }
            .onTapGesture(count: 2) {
                navigation.selectedFileEntryPath = entry.path
                if entry.isDirectory {
                    onDrillDown(entry.path)
                } else {
                    onPreviewQuickLook(entry.path)
                }
            }
            .onTapGesture(count: 1) {
                navigation.selectedFileEntryPath = entry.path
            }
            .contextMenu {
                if entry.isDirectory {
                    Button("在应用内进入目录") { onDrillDown(entry.path) }
                    Button("在 Finder 中打开") { onOpenInFinder(entry.path) }
                } else {
                    Button("Quick Look 预览") { onPreviewQuickLook(entry.path) }
                    Button("使用默认应用打开") { onOpenWithDefaultApp(entry.path) }
                    Button("在 Finder 中显示") { onRevealInFinder(entry.path) }
                }
                Divider()
                Button("复制路径") { onCopyPath(entry.path) }
            }

            if entry.isDirectory && isExpanded {
                let isSubLoading = catalog.loadingTopEntriesPaths.contains(entry.path)
                let subEntries = catalog.topEntriesCache[entry.path] ?? []
                if isSubLoading && subEntries.isEmpty {
                    HStack(spacing: 6) {
                        Spacer().frame(width: CGFloat(depth + 1) * 18 + 20)
                        ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                        Text("加载中...").font(.system(size: 11)).foregroundColor(HubTheme.textTertiary)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(subEntries) { child in
                        BrowserTreeEntryNode(
                            catalog: catalog,
                            navigation: navigation,
                            entry: child,
                            depth: depth + 1,
                            expandedDirectories: $expandedDirectories,
                            onDrillDown: onDrillDown,
                            onLoadDirectory: onLoadDirectory,
                            onPreviewQuickLook: onPreviewQuickLook,
                            onOpenInFinder: onOpenInFinder,
                            onRevealInFinder: onRevealInFinder,
                            onOpenWithDefaultApp: onOpenWithDefaultApp,
                            onCopyPath: onCopyPath
                        )
                    }
                }
            }
        }
    }
}
