import SwiftUI
import WorkspaceHubCore

struct SidebarView: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore
    @ObservedObject var scanProgress: ScanProgressStore
    let width: CGFloat
    let onAddRoot: () -> Void
    let onToggleRootMode: (ScanRoot) -> Void
    let onToggleSectionCollapsed: (SidebarSectionKind) -> Void
    let onToggleSectionHidden: (SidebarSectionKind) -> Void
    let onMoveSection: (SidebarSectionKind, Int) -> Void
    let onToggleCategoryHidden: (WorkspaceCategory) -> Void
    let onToggleSourceHidden: (AgentSource) -> Void
    let onResetSidebarCustomization: () -> Void
    let onOpenSettings: () -> Void
    let onOpenPrivacySettings: () -> Void
    let onCollapseSidebar: () -> Void

    @Namespace private var navNamespace
    @State private var hoveredDestination: SidebarDestination?
    @State private var isCustomizePopoverPresented = false

    private var config: SidebarCustomization {
        catalog.settings.sidebarConfig
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部对齐透明标题栏（左侧留出红黄绿交通灯空间，右侧放置自定义与收起按钮）
            HStack(spacing: 4) {
                Spacer()
                HubIconButton(
                    systemImage: "slider.horizontal.3",
                    isActive: isCustomizePopoverPresented,
                    size: 26,
                    iconSize: 12.5,
                    helpText: "自定义侧边栏"
                ) {
                    isCustomizePopoverPresented.toggle()
                }
                .popover(isPresented: $isCustomizePopoverPresented, arrowEdge: .bottom) {
                    SidebarCustomizationPopover(
                        config: config,
                        onToggleSectionHidden: onToggleSectionHidden,
                        onMoveSection: onMoveSection,
                        onToggleCategoryHidden: onToggleCategoryHidden,
                        onToggleSourceHidden: onToggleSourceHidden,
                        onReset: onResetSidebarCustomization
                    )
                }

                HubIconButton(
                    systemImage: "sidebar.left",
                    size: 26,
                    iconSize: 13,
                    helpText: "隐藏侧栏 (⌥⌘S)",
                    action: onCollapseSidebar
                )
            }
            .padding(.horizontal, 12)
            .frame(height: 44)

            // 品牌标识条（位于红黄绿交通灯下方，避免重叠）
            HStack(spacing: 8) {
                SidebarBrandMark()
                Text("Workspace Hub")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(config.sectionOrder, id: \.self) { sectionKind in
                        if !config.hiddenSections.contains(sectionKind) {
                            sectionBlock(for: sectionKind)
                        }
                    }

                    // TCC 系统隐私受限提醒
                    if !catalog.restrictedPaths.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.shield")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(HubTheme.warningAmber)
                                Text("系统隐私权限受限 (\(catalog.restrictedPaths.count))")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(HubTheme.textPrimary)
                                    .monospacedDigit()
                            }

                            Text("部分目录被 macOS 隐私保护拒绝读取，请前往系统设置授权。")
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button(action: onOpenPrivacySettings) {
                                HStack(spacing: 4) {
                                    Text("打开隐私设置")
                                    Image(systemName: "arrow.up.forward")
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(HubTheme.warningAmber)
                            }
                            .buttonStyle(.plain)
                            .help("前往 macOS 系统设置 -> 隐私与安全性")
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(HubTheme.warningAmber.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(HubTheme.warningAmber.opacity(0.28), lineWidth: 1)
                                )
                        )
                        .padding(.horizontal, 10)
                    }
                }
                .padding(.vertical, 8)
            }

            // 底部扫描进度 + 快捷操作
            VStack(spacing: 8) {
                if scanProgress.snapshot.isScanning {
                    HStack(spacing: 8) {
                        ProgressView()
                            .scaleEffect(0.6)
                            .frame(width: 14, height: 14)
                        Text("扫描中 \(scanProgress.snapshot.discoveredWorkspaceCount) 项...")
                            .font(.system(size: 11))
                            .foregroundColor(HubTheme.textSecondary)
                            .monospacedDigit()
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                }

                Divider()
                    .background(HubTheme.hairlineBorder)

                HStack(spacing: 6) {
                    Button(action: onOpenSettings) {
                        HStack(spacing: 7) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("设置与根目录")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text("⌘,")
                                .font(.system(size: 10.5))
                                .foregroundColor(HubTheme.textTertiary)
                        }
                        .foregroundColor(HubTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .hubHoverSurface(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .help("打开设置 (⌘,)")

                    HubIconButton(
                        systemImage: "folder.badge.plus",
                        size: 26,
                        iconSize: 12.5,
                        helpText: "添加扫描目录",
                        action: onAddRoot
                    )
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .frame(width: width)
        .background(HubTheme.sidebarBackground)
    }

    @ViewBuilder
    private func sectionBlock(for kind: SidebarSectionKind) -> some View {
        let isCollapsed = config.collapsedSections.contains(kind)
        switch kind {
        case .main:
            CollapsibleSidebarSection(
                title: kind.displayName,
                isCollapsed: isCollapsed,
                onToggleCollapse: { onToggleSectionCollapsed(kind) }
            ) {
                navRow(.allWorkspaces, icon: "square.grid.2x2", count: catalog.workspaces.count)
                navRow(.recentWorkspaces, icon: "clock", count: recentCount)
                navRow(
                    .trackedWorkspaces,
                    icon: "pin",
                    count: catalog.trackedCount,
                    showBlueDot: catalog.unreadTrackedCount > 0
                )
                navRow(.deliverables, icon: "shippingbox", count: catalog.deliverables.count)
            }

        case .roots:
            let enabledRoots = catalog.roots.filter(\.isEnabled)
            CollapsibleSidebarSection(
                title: kind.displayName,
                isCollapsed: isCollapsed,
                onToggleCollapse: { onToggleSectionCollapsed(kind) },
                trailingActionIcon: "plus",
                trailingActionHelp: "添加扫描目录",
                onTrailingAction: onAddRoot
            ) {
                if enabledRoots.isEmpty {
                    Button(action: onAddRoot) {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 11.5))
                            Text("添加本地工作目录...")
                                .font(.system(size: 11.5))
                            Spacer()
                        }
                        .foregroundColor(HubTheme.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .hubHoverSurface(cornerRadius: 6)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                } else {
                    ForEach(enabledRoots) { root in
                        let count = rootWorkspaceCount(root.path)
                        navRow(
                            .root(root.path),
                            icon: root.mode == .selfDirectory ? "folder.fill" : "folder",
                            count: count
                        )
                        .contextMenu {
                            Button(root.mode == .subdirectories ? "切换为自身模式" : "切换为子目录模式") {
                                onToggleRootMode(root)
                            }
                        }
                    }
                }
            }

        case .categories:
            CollapsibleSidebarSection(
                title: kind.displayName,
                isCollapsed: isCollapsed,
                onToggleCollapse: { onToggleSectionCollapsed(kind) }
            ) {
                ForEach(WorkspaceCategory.allCases, id: \.self) { category in
                    let isSelected = navigation.destination == .category(category)
                    let isHidden = config.hiddenCategories.contains(category)
                    let count = categoryCount(category)
                    if (!isHidden && count > 0) || isSelected {
                        navRow(.category(category), icon: category.symbolName, count: count)
                    }
                }
            }

        case .sources:
            CollapsibleSidebarSection(
                title: kind.displayName,
                isCollapsed: isCollapsed,
                onToggleCollapse: { onToggleSectionCollapsed(kind) }
            ) {
                ForEach(AgentSource.allCases, id: \.self) { source in
                    let isSelected = navigation.destination == .source(source)
                    let isHidden = config.hiddenSources.contains(source)
                    let count = sourceCount(source)
                    if (!isHidden && count > 0) || isSelected {
                        navRow(.source(source), icon: source.symbolName, count: count)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func navRow(
        _ destination: SidebarDestination,
        icon: String,
        count: Int,
        showBlueDot: Bool = false
    ) -> some View {
        let isSelected = navigation.destination == destination
        let isHovered = hoveredDestination == destination

        Button {
            withAnimation(HubTheme.quickSpring) {
                navigation.exitWorkspaceBrowser()
                navigation.destination = destination
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(isSelected ? HubTheme.accentBlue : HubTheme.textSecondary)
                    .frame(width: 16)

                Text(destination.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? HubTheme.textPrimary : HubTheme.textSecondary)
                    .lineLimit(1)

                if showBlueDot {
                    Circle()
                        .fill(HubTheme.accentBlue)
                        .frame(width: 6, height: 6)
                }

                Spacer()

                Text("\(count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isSelected ? HubTheme.textPrimary.opacity(0.8) : HubTheme.textTertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.09))
                        .matchedGeometryEffect(id: "sidebar_active_pill", in: navNamespace)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                hoveredDestination = hovering ? destination : (hoveredDestination == destination ? nil : hoveredDestination)
            }
        }
        .padding(.horizontal, 10)
        .help("切换到「\(destination.title)」")
    }

    private var recentCount: Int {
        let cutoff = Date().addingTimeInterval(-14 * 24 * 3600)
        return catalog.workspaces.reduce(0) { partial, ws in
            let hitMod = ws.modifiedAt.map { $0 >= cutoff } ?? false
            let hitAcc = ws.lastAccessedAt.map { $0 >= cutoff } ?? false
            return partial + ((hitMod || hitAcc) ? 1 : 0)
        }
    }

    private func rootWorkspaceCount(_ rootPath: String) -> Int {
        catalog.workspaces.reduce(0) { $0 + ($1.rootPath == rootPath ? 1 : 0) }
    }

    private func categoryCount(_ category: WorkspaceCategory) -> Int {
        catalog.workspaces.reduce(0) { $0 + ($1.category == category ? 1 : 0) }
    }

    private func sourceCount(_ source: AgentSource) -> Int {
        catalog.workspaces.reduce(0) { $0 + ($1.agentSource == source ? 1 : 0) }
    }
}

private struct CollapsibleSidebarSection<Content: View>: View {
    let title: String
    let isCollapsed: Bool
    let onToggleCollapse: () -> Void
    var trailingActionIcon: String? = nil
    var trailingActionHelp: String = ""
    var onTrailingAction: (() -> Void)? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Button(action: onToggleCollapse) {
                    HStack(spacing: 4) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(HubTheme.textTertiary)
                            .frame(width: 10)

                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(HubTheme.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? "展开「\(title)」" : "折叠「\(title)」")

                Spacer()

                if let trailingActionIcon, let onTrailingAction {
                    HubIconButton(
                        systemImage: trailingActionIcon,
                        size: 18,
                        iconSize: 10,
                        helpText: trailingActionHelp,
                        action: onTrailingAction
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 2)

            if !isCollapsed {
                content
            }
        }
    }
}

private struct SidebarCustomizationPopover: View {
    let config: SidebarCustomization
    let onToggleSectionHidden: (SidebarSectionKind) -> Void
    let onMoveSection: (SidebarSectionKind, Int) -> Void
    let onToggleCategoryHidden: (WorkspaceCategory) -> Void
    let onToggleSourceHidden: (AgentSource) -> Void
    let onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("自定义侧边栏")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)
                Spacer()
                Button("恢复默认", action: onReset)
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.accentBlue)
                    .buttonStyle(.plain)
            }

            Divider().background(HubTheme.hairlineBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("分组顺序与显示")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HubTheme.textSecondary)

                ForEach(Array(config.sectionOrder.enumerated()), id: \.element) { index, section in
                    let isVisible = !config.hiddenSections.contains(section)
                    HStack(spacing: 8) {
                        Toggle(
                            section.displayName,
                            isOn: Binding(
                                get: { isVisible },
                                set: { _ in onToggleSectionHidden(section) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .disabled(section == .main)

                        Spacer()

                        HStack(spacing: 2) {
                            HubIconButton(
                                systemImage: "chevron.up",
                                size: 20,
                                iconSize: 10,
                                helpText: "上移分组",
                                isDisabled: index == 0
                            ) {
                                onMoveSection(section, -1)
                            }
                            HubIconButton(
                                systemImage: "chevron.down",
                                size: 20,
                                iconSize: 10,
                                helpText: "下移分组",
                                isDisabled: index == config.sectionOrder.count - 1
                            ) {
                                onMoveSection(section, 1)
                            }
                        }
                    }
                }
            }

            Divider().background(HubTheme.hairlineBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("显示的类型归类")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HubTheme.textSecondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                    ForEach(WorkspaceCategory.allCases, id: \.self) { category in
                        Toggle(
                            category.displayName,
                            isOn: Binding(
                                get: { !config.hiddenCategories.contains(category) },
                                set: { _ in onToggleCategoryHidden(category) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                    }
                }
            }

            Divider().background(HubTheme.hairlineBorder)

            VStack(alignment: .leading, spacing: 6) {
            Text("显示的 Agent 来源")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(HubTheme.textSecondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                    ForEach(AgentSource.allCases, id: \.self) { source in
                        Toggle(
                            source.displayName,
                            isOn: Binding(
                                get: { !config.hiddenSources.contains(source) },
                                set: { _ in onToggleSourceHidden(source) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 286)
        .background(HubTheme.modalBackground)
    }
}

private struct SidebarBrandMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(white: 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                )

            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 4, height: 10)
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                        .fill(HubTheme.accentBlue)
                        .frame(width: 6, height: 4.5)
                    RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                        .fill(Color.white.opacity(0.55))
                        .frame(width: 6, height: 3.5)
                }
            }
        }
        .frame(width: 20, height: 20)
    }
}
