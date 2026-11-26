import SwiftUI
import WorkspaceHubCore

struct TopToolbarView: View {
    @ObservedObject var navigation: NavigationSelectionStore
    @ObservedObject var scanProgress: ScanProgressStore
    let resultCount: Int
    let uiScale: CGFloat
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 1. 顶部透明标题栏高度对齐条（44pt）：侧栏收起时“显示侧栏”留在红黄绿按钮右侧且水平对齐
            HStack(spacing: 10) {
                if !navigation.isSidebarVisible {
                    // 红黄绿窗口按钮安全区（物理坐标约 74pt），在任意缩放倍率下保持不撞车
                    Spacer()
                        .frame(width: 74 / max(uiScale, 0.5))

                    HubIconButton(
                        systemImage: "sidebar.left",
                        size: 26,
                        iconSize: 13,
                        helpText: "显示侧栏 (⌥⌘S)"
                    ) {
                        withAnimation(HubTheme.quickSpring) {
                            navigation.isSidebarVisible = true
                        }
                    }
                }

                // 搜索框
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(HubTheme.textTertiary)

                    AppKitSearchField(
                        text: $navigation.searchQuery,
                        placeholder: "搜索名称、别名、备注、路径或顶层文件 (⌘F)",
                        focusTrigger: navigation.searchFocusTrigger
                    )
                    .frame(height: 20)

                    if !navigation.searchQuery.isEmpty {
                        HubIconButton(
                            systemImage: "xmark.circle.fill",
                            size: 18,
                            iconSize: 11,
                            helpText: "清空搜索"
                        ) {
                            navigation.searchQuery = ""
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .frame(maxWidth: navigation.isCompactWidth ? 260 : 360)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(HubTheme.recessedWellBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                        )
                )

                Spacer(minLength: 8)

                // 工具操作区
                HStack(spacing: 6) {
                    if navigation.destination != .deliverables {
                        // 排序菜单
                        Menu {
                            ForEach(WorkspaceSortOption.allCases, id: \.self) { option in
                                Button {
                                    navigation.sortOption = option
                                } label: {
                                    HStack {
                                        Text(option.displayName)
                                        if navigation.sortOption == option {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 11, weight: .medium))
                                if !navigation.isCompactWidth {
                                    Text(navigation.sortOption.displayName)
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                            }
                            .foregroundColor(HubTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                                    )
                            )
                        }
                        .menuStyle(.borderlessButton)
                        .help("切换排序方式")

                        // 多条件筛选弹窗按钮
                        Button {
                            navigation.isFilterPopoverPresented.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 11.5, weight: .medium))
                                if !navigation.isCompactWidth {
                                    Text("筛选")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                if navigation.filterCriteria.activeCount > 0 {
                                    Text("\(navigation.filterCriteria.activeCount)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(HubTheme.accentBlue))
                                        .monospacedDigit()
                                }
                            }
                            .foregroundColor(navigation.filterCriteria.activeCount > 0 ? HubTheme.accentBlue : HubTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(navigation.filterCriteria.activeCount > 0 ? HubTheme.accentBlue.opacity(0.14) : Color.white.opacity(0.05))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(navigation.filterCriteria.activeCount > 0 ? HubTheme.accentBlue.opacity(0.45) : HubTheme.hairlineBorder, lineWidth: 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $navigation.isFilterPopoverPresented, arrowEdge: .bottom) {
                            FilterPopoverView(filter: $navigation.filterCriteria)
                        }
                        .help("多条件筛选工作区")

                        // 卡片 / 列表双视图分段切换器
                        RecessedSegmentedControl(
                            options: WorkspaceViewMode.allCases,
                            selection: $navigation.viewMode,
                            title: { navigation.isCompactWidth ? "" : $0.displayName },
                            systemImage: { $0.symbolName },
                            helpText: { "切换为\($0.displayName)视图 (⇧⌘L)" }
                        )
                    }

                    HubIconButton(
                        systemImage: "arrow.clockwise",
                        size: 27,
                        iconSize: 12.5,
                        helpText: "重新扫描全部根目录 (⌘R)",
                        isDisabled: scanProgress.snapshot.isScanning,
                        action: onRefresh
                    )

                    if !navigation.isSidebarVisible {
                        HubIconButton(
                            systemImage: "gearshape",
                            size: 27,
                            iconSize: 12.5,
                            helpText: "打开设置 (⌘,)",
                            action: onOpenSettings
                        )
                    }

                    HubIconButton(
                        systemImage: "sidebar.right",
                        isActive: navigation.isInspectorVisible,
                        size: 27,
                        iconSize: 13,
                        helpText: navigation.isInspectorVisible ? "隐藏右侧详情 (⌥⌘I)" : "显示右侧详情 (⌥⌘I)"
                    ) {
                        withAnimation(HubTheme.quickSpring) {
                            navigation.isInspectorVisible.toggle()
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)

            // 2. 主标题栏（与下方内容严格左对齐，绝不与左上角按钮撞车）
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(navigation.destination.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)

                Text("\(resultCount) 项")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(HubTheme.textTertiary)
                    .monospacedDigit()

                if navigation.filterCriteria.activeCount > 0 && navigation.destination != .deliverables {
                    Button("清除筛选") {
                        navigation.filterCriteria.reset()
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(HubTheme.accentBlue)
                    .buttonStyle(.plain)
                    .help("重置当前筛选条件")
                }

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 10)

            Rectangle()
                .fill(HubTheme.hairlineBorder)
                .frame(height: 1)
        }
        .background(HubTheme.contentBackground)
    }
}

private struct FilterPopoverView: View {
    @Binding var filter: WorkspaceFilterCriteria

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("筛选条件")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)
                Spacer()
                if filter.activeCount > 0 {
                    Button("重置") {
                        filter.reset()
                    }
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.accentBlue)
                    .buttonStyle(.plain)
                }
            }

            Divider().background(HubTheme.hairlineBorder)

            filterGroup(title: "Agent 来源") {
                FlowChipsRow(items: AgentSource.allCases, selected: $filter.sources, label: \.displayName)
            }

            filterGroup(title: "类型归类") {
                FlowChipsRow(items: WorkspaceCategory.allCases, selected: $filter.categories, label: \.displayName)
            }

            filterGroup(title: "进度状态") {
                FlowChipsRow(items: ProgressStatus.allCases, selected: $filter.progressStatuses, label: \.displayName)
            }

            Divider().background(HubTheme.hairlineBorder)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("仅显示追踪中的工作区", isOn: $filter.onlyTracked)
                    .font(.system(size: 12))
                Toggle("仅显示包含成品文件的工作区", isOn: $filter.onlyWithDeliverables)
                    .font(.system(size: 12))
            }
            .toggleStyle(.checkbox)
        }
        .padding(16)
        .frame(width: 310)
        .background(HubTheme.modalBackground)
    }

    @ViewBuilder
    private func filterGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(HubTheme.textSecondary)
            content()
        }
    }
}

private struct FlowChipsRow<Item: Hashable>: View {
    let items: [Item]
    @Binding var selected: Set<Item>
    let label: (Item) -> String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                let active = selected.contains(item)
                Button {
                    if active {
                        selected.remove(item)
                    } else {
                        selected.insert(item)
                    }
                } label: {
                    Text(label(item))
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .foregroundColor(active ? .white : HubTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(active ? HubTheme.accentBlue.opacity(0.85) : Color.white.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(active ? HubTheme.accentBlue : HubTheme.hairlineBorder, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
