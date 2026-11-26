import SwiftUI
import WorkspaceHubCore

/// 右侧详情面板：严格复用同一实例与输入框（不用 .id() 强制销毁重建），切换工作区时自动提交上一项未保存草稿
struct InspectorView: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore

    let onSaveWorkflow: (_ path: String, _ alias: String?, _ status: ProgressStatus, _ note: String?, _ isTracked: Bool) -> Void
    let onMarkChangesRead: (_ path: String) -> Void
    let onLoadDirectory: (String) -> Void
    let onOpenInMainBrowser: (String, String?) -> Void
    let onOpenInFinder: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onOpenWithDefaultApp: (String) -> Void
    let onPreviewQuickLook: (String) -> Void
    let onCopyPath: (String) -> Void

    @State private var loadedPath: String? = nil
    @State private var draftAlias: String = ""
    @State private var draftNote: String = ""
    @State private var draftStatus: ProgressStatus = .none
    @State private var draftTracked: Bool = false
    @State private var inspectorSubdirPath: String? = nil
    @State private var expandedInspectorDirs: Set<String> = []

    private var currentWorkspace: WorkspaceRecord? {
        guard let path = navigation.selectedWorkspacePath else { return nil }
        return catalog.workspacesByPath[path]
    }

    private var selectedDeliverable: DeliverableArtifact? {
        guard let path = navigation.selectedDeliverablePath else { return nil }
        return catalog.deliverables.first(where: { $0.path == path })
    }

    var body: some View {
        Group {
            if let ws = currentWorkspace {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 16) {
                        headerSection(ws)

                        if let deliv = selectedDeliverable {
                            selectedDeliverableCard(deliv)
                        }

                        actionsBar(ws)
                        workflowEditorSection(ws)
                        metadataSection(ws)

                        let deliverables = catalog.deliverablesByWorkspace[ws.path] ?? []
                        if !deliverables.isEmpty {
                            deliverablesSection(deliverables)
                        }

                        let changes = catalog.changeEventsCache[ws.path] ?? []
                        if ws.isTracked || !changes.isEmpty {
                            changesSection(ws: ws, changes: changes)
                        }

                        topEntriesSection(ws)
                    }
                    .padding(16)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 26, weight: .light))
                        .foregroundColor(HubTheme.textTertiary)
                    Text("选择一个工作区查看详情")
                        .font(.system(size: 13))
                        .foregroundColor(HubTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity)
        .background(HubTheme.inspectorBackground)
        .onAppear {
            syncDrafts(for: currentWorkspace, commitPrevious: false)
        }
        .onChange(of: navigation.selectedWorkspacePath) { _ in
            if NSApp.keyWindow?.firstResponder is NSTextView {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            inspectorSubdirPath = nil
            expandedInspectorDirs.removeAll()
            syncDrafts(for: currentWorkspace, commitPrevious: true)
        }
        .onChange(of: currentWorkspace?.isTracked) { newValue in
            if let newValue, loadedPath == currentWorkspace?.path {
                draftTracked = newValue
            }
        }
        .onDisappear {
            commitPendingDraftIfNeeded()
        }
    }

    // MARK: - 头部与操作

    @ViewBuilder
    private func headerSection(_ ws: WorkspaceRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: ws.category.symbolName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(HubTheme.accentBlue)
                    .frame(width: 34, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(HubTheme.accentBlue.opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(ws.displayTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(HubTheme.textPrimary)
                        .lineLimit(2)

                    if let alias = ws.alias, !alias.isEmpty, alias != ws.name {
                        Text("原目录: \(ws.name)")
                            .font(.system(size: 11))
                            .foregroundColor(HubTheme.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                HubIconButton(
                    systemImage: draftTracked ? "pin.fill" : "pin",
                    isActive: draftTracked,
                    size: 28,
                    iconSize: 13,
                    helpText: draftTracked ? "取消实时追踪" : "钉住并开启实时追踪"
                ) {
                    draftTracked.toggle()
                    commitDraft(for: ws.path)
                }
            }

            Text(ws.path)
                .font(.system(size: 11))
                .foregroundColor(HubTheme.textTertiary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private func actionsBar(_ ws: WorkspaceRecord) -> some View {
        HStack(spacing: 6) {
            HubActionButton(
                title: "Finder",
                systemImage: "folder",
                style: .primary,
                helpText: "在 Finder 中打开目录"
            ) {
                onOpenInFinder(ws.path)
            }

            HubActionButton(
                title: "默认应用",
                systemImage: "arrow.up.forward.app",
                style: .secondary,
                helpText: "使用系统默认应用打开"
            ) {
                onOpenWithDefaultApp(ws.path)
            }

            HubActionButton(
                title: "预览",
                systemImage: "eye",
                style: .secondary,
                helpText: "Quick Look 预览 (空格)"
            ) {
                if let first = catalog.deliverablesByWorkspace[ws.path]?.first {
                    onPreviewQuickLook(first.path)
                } else {
                    onPreviewQuickLook(ws.path)
                }
            }

            HubIconButton(
                systemImage: "doc.on.doc",
                size: 28,
                iconSize: 12,
                helpText: "复制工作区路径"
            ) {
                onCopyPath(ws.path)
            }
        }
    }

    @ViewBuilder
    private func selectedDeliverableCard(_ deliv: DeliverableArtifact) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: deliv.kind.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(HubTheme.accentBlue)
                Text("当前选中成品")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(HubTheme.accentBlue)
                Spacer()
                Text(HubFormatters.fileSize(deliv.sizeBytes))
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textSecondary)
                    .monospacedDigit()
            }

            Text(deliv.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(HubTheme.textPrimary)
                .lineLimit(2)

            HStack(spacing: 6) {
                HubActionButton(title: "预览", systemImage: "eye", style: .secondary, helpText: "Quick Look 预览成品") {
                    onPreviewQuickLook(deliv.path)
                }
                HubActionButton(title: "显示", systemImage: "folder", style: .secondary, helpText: "在 Finder 中显示成品") {
                    onRevealInFinder(deliv.path)
                }
                HubIconButton(systemImage: "doc.on.doc", size: 26, iconSize: 11, helpText: "复制成品路径") {
                    onCopyPath(deliv.path)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(HubTheme.accentBlue.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(HubTheme.accentBlue.opacity(0.28), lineWidth: 1)
                )
        )
    }

    // MARK: - 本地工作流编辑（复用控件实例）

    @ViewBuilder
    private func workflowEditorSection(_ ws: WorkspaceRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("本地工作流")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(HubTheme.textSecondary)

            VStack(alignment: .leading, spacing: 5) {
                Text("本地别名（不改硬盘目录名）")
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)

                AppKitTextField(
                    text: $draftAlias,
                    placeholder: "输入便于记忆的别名...",
                    onCommit: { _ in
                        commitLoadedDraft()
                    }
                )
                .frame(height: 22)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(HubTheme.recessedWellBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                        )
                )
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("进度状态")
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(ProgressStatus.allCases, id: \.self) { status in
                        let active = draftStatus == status
                        Button {
                            draftStatus = status
                            commitDraft(for: ws.path)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(HubFormatters.statusColor(status))
                                    .frame(width: 6, height: 6)
                                Text(status.displayName)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? HubTheme.textPrimary : HubTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? Color.white.opacity(0.11) : HubTheme.recessedWellBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(active ? HubFormatters.statusColor(status).opacity(0.55) : HubTheme.hairlineBorder, lineWidth: 1)
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .help("设为「\(status.displayName)」")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("一句话备注")
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)

                AppKitTextField(
                    text: $draftNote,
                    placeholder: "记录下一步待办或交付说明...",
                    onCommit: { _ in
                        commitLoadedDraft()
                    }
                )
                .frame(height: 22)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(HubTheme.recessedWellBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                        )
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(HubTheme.cardBackground.opacity(0.7))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                )
        )
    }

    // MARK: - 基础信息

    @ViewBuilder
    private func metadataSection(_ ws: WorkspaceRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("基础信息")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(HubTheme.textSecondary)

            VStack(spacing: 6) {
                metaRow("Agent 来源", ws.agentSource.displayName)
                metaRow("自动归类", ws.category.displayName)
                metaRow("可见文件", "\(ws.fileCount) 项", mono: true)
                metaRow("可交付成品", "\(ws.deliverableCount) 项", mono: true)
                metaRow("修改时间", HubFormatters.fullDateTime(ws.modifiedAt), mono: true)
                metaRow("创建时间", HubFormatters.fullDateTime(ws.createdAt), mono: true)
                metaRow("最近访问", HubFormatters.fullDateTime(ws.lastAccessedAt), mono: true)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HubTheme.cardBackground.opacity(0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                    )
            )
        }
    }

    @ViewBuilder
    private func metaRow(_ label: String, _ value: String, mono: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundColor(HubTheme.textTertiary)
            Spacer()
            if mono {
                Text(value)
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.textSecondary)
                    .monospacedDigit()
            } else {
                Text(value)
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.textSecondary)
            }
        }
    }

    // MARK: - 交付成品快览

    @ViewBuilder
    private func deliverablesSection(_ items: [DeliverableArtifact]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("交付成品")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HubTheme.textSecondary)
                Spacer()
                Text("\(items.count)")
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .monospacedDigit()
            }

            VStack(spacing: 4) {
                ForEach(items.prefix(12)) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.kind.symbolName)
                            .font(.system(size: 11))
                            .foregroundColor(HubTheme.accentBlue)
                        Text(item.name)
                            .font(.system(size: 12))
                            .foregroundColor(HubTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        HubIconButton(systemImage: "eye", size: 22, iconSize: 10.5, helpText: "Quick Look 预览") {
                            onPreviewQuickLook(item.path)
                        }
                        HubIconButton(systemImage: "folder", size: 22, iconSize: 10.5, helpText: "在 Finder 中显示") {
                            onRevealInFinder(item.path)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .hubHoverSurface(cornerRadius: 6)
                }
            }
        }
    }

    // MARK: - 最近追踪变动

    @ViewBuilder
    private func changesSection(ws: WorkspaceRecord, changes: [WorkspaceChangeEvent]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近变动")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HubTheme.textSecondary)
                Spacer()
                if ws.hasUnreadChanges {
                    Button("标记已读") {
                        onMarkChangesRead(ws.path)
                    }
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.accentBlue)
                    .buttonStyle(.plain)
                }
            }

            if changes.isEmpty {
                Text("实时监听中，暂无新文件变动")
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.textTertiary)
                    .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(changes.prefix(8)) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.summary)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(HubTheme.textPrimary)
                                .lineLimit(2)
                            Text(HubFormatters.fullDateTime(event.detectedAt))
                                .font(.system(size: 10.5))
                                .foregroundColor(HubTheme.textTertiary)
                                .monospacedDigit()
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                    }
                }
            }
        }
    }

    // MARK: - 目录文件清单（融合树形展开 + 面包屑下钻 + 懒加载）

    @ViewBuilder
    private func topEntriesSection(_ ws: WorkspaceRecord) -> some View {
        let activeDir = inspectorSubdirPath ?? ws.path
        let stdActiveDir = URL(fileURLWithPath: activeDir).standardizedFileURL.path
        let stdRoot = URL(fileURLWithPath: ws.path).standardizedFileURL.path
        let isAtSubdir = stdActiveDir != stdRoot
        let isLoading = catalog.loadingTopEntriesPaths.contains(stdActiveDir)
        let loadError = catalog.directoryLoadErrors[stdActiveDir]
        let entries = catalog.topEntriesCache[stdActiveDir] ?? []

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("文件清单")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HubTheme.textSecondary)

                Spacer()

                HubIconButton(
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    size: 20,
                    iconSize: 10,
                    helpText: "在主视图浏览当前目录"
                ) {
                    onOpenInMainBrowser(ws.path, stdActiveDir)
                }

                if isLoading {
                    ProgressView()
                        .scaleEffect(0.55)
                        .frame(width: 14, height: 14)
                } else {
                    Text("\(entries.count)")
                        .font(.system(size: 11))
                        .foregroundColor(HubTheme.textTertiary)
                        .monospacedDigit()
                }
            }

            if isAtSubdir {
                HStack(spacing: 6) {
                    Button {
                        let parent = URL(fileURLWithPath: stdActiveDir).deletingLastPathComponent().standardizedFileURL.path
                        if parent == stdRoot || !parent.hasPrefix(stdRoot) {
                            inspectorSubdirPath = nil
                            onLoadDirectory(stdRoot)
                        } else {
                            inspectorSubdirPath = parent
                            onLoadDirectory(parent)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("上一级")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(HubTheme.accentBlue)
                    }
                    .buttonStyle(.plain)

                    Text(URL(fileURLWithPath: stdActiveDir).lastPathComponent)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(HubTheme.textSecondary)
                        .lineLimit(1)

                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
            }

            if let loadError {
                VStack(alignment: .leading, spacing: 6) {
                    Text("读取失败: \(loadError)")
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.warningAmber)
                    Button("重试加载") {
                        onLoadDirectory(stdActiveDir)
                    }
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.accentBlue)
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            } else if entries.isEmpty && !isLoading {
                Text("当前目录无可见条目")
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.textTertiary)
            } else {
                LazyVStack(spacing: 3) {
                    ForEach(entries) { entry in
                        InspectorTreeEntryNode(
                            catalog: catalog,
                            navigation: navigation,
                            entry: entry,
                            depth: 0,
                            expandedDirs: $expandedInspectorDirs,
                            onDrillDown: { dirPath in
                                inspectorSubdirPath = dirPath
                                onLoadDirectory(dirPath)
                            },
                            onLoadDirectory: onLoadDirectory,
                            onOpenInMainBrowser: { dirPath in
                                onOpenInMainBrowser(ws.path, dirPath)
                            },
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

    // MARK: - 草稿同步与切换自动提交

    private func syncDrafts(for nextWorkspace: WorkspaceRecord?, commitPrevious: Bool) {
        if commitPrevious {
            commitPendingDraftIfNeeded()
        }
        guard let ws = nextWorkspace else {
            loadedPath = nil
            draftAlias = ""
            draftNote = ""
            draftStatus = .none
            draftTracked = false
            return
        }
        loadedPath = ws.path
        draftAlias = ws.alias ?? ""
        draftNote = ws.note ?? ""
        draftStatus = ws.progressStatus
        draftTracked = ws.isTracked
    }

    private func commitPendingDraftIfNeeded() {
        guard let prevPath = loadedPath,
              let prevRecord = catalog.workspacesByPath[prevPath] else {
            return
        }
        let normAlias = draftAlias.trimmingCharacters(in: .whitespacesAndNewlines)
        let normNote = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let oldAlias = prevRecord.alias ?? ""
        let oldNote = prevRecord.note ?? ""

        if normAlias != oldAlias || normNote != oldNote || draftStatus != prevRecord.progressStatus || draftTracked != prevRecord.isTracked {
            onSaveWorkflow(prevPath, normAlias, draftStatus, normNote, draftTracked)
        }
    }

    private func commitDraft(for path: String) {
        onSaveWorkflow(path, draftAlias, draftStatus, draftNote, draftTracked)
    }

    private func commitLoadedDraft() {
        guard let targetPath = loadedPath else { return }
        onSaveWorkflow(targetPath, draftAlias, draftStatus, draftNote, draftTracked)
    }
}

private struct InspectorTreeEntryNode: View {
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore
    let entry: WorkspaceTopEntry
    let depth: Int
    @Binding var expandedDirs: Set<String>
    let onDrillDown: (String) -> Void
    let onLoadDirectory: (String) -> Void
    let onOpenInMainBrowser: (String) -> Void
    let onPreviewQuickLook: (String) -> Void
    let onOpenInFinder: (String) -> Void
    let onRevealInFinder: (String) -> Void
    let onOpenWithDefaultApp: (String) -> Void
    let onCopyPath: (String) -> Void

    private var isExpanded: Bool {
        expandedDirs.contains(entry.path)
    }

    private var isSelected: Bool {
        navigation.selectedFileEntryPath == entry.path
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                if depth > 0 {
                    Spacer().frame(width: CGFloat(depth) * 14)
                }

                if entry.isDirectory && depth < 3 {
                    Button {
                        if isExpanded {
                            expandedDirs.remove(entry.path)
                        } else {
                            expandedDirs.insert(entry.path)
                            onLoadDirectory(entry.path)
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(HubTheme.textTertiary)
                            .frame(width: 12, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "收起" : "展开子目录")
                } else {
                    Spacer().frame(width: 12)
                }

                Image(systemName: entry.isDirectory ? "folder" : (entry.isDeliverable ? "doc.richtext" : "doc"))
                    .font(.system(size: 11))
                    .foregroundColor(entry.isDirectory ? HubTheme.textSecondary : (entry.isDeliverable ? HubTheme.accentBlue : HubTheme.textTertiary))
                    .frame(width: 14)

                Text(entry.name)
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.textPrimary)
                    .lineLimit(1)

                Spacer()

                if let size = entry.sizeBytes {
                    Text(HubFormatters.fileSize(size))
                        .font(.system(size: 10.5))
                        .foregroundColor(HubTheme.textTertiary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? HubTheme.cardSelectedBackground : Color.clear)
            )
            .hubHoverSurface(cornerRadius: 6)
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
                    Button("进入目录") { onDrillDown(entry.path) }
                    Button("在主视图打开") { onOpenInMainBrowser(entry.path) }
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
                        Spacer().frame(width: CGFloat(depth + 1) * 14 + 18)
                        ProgressView().scaleEffect(0.45).frame(width: 10, height: 10)
                        Text("加载中...").font(.system(size: 10.5)).foregroundColor(HubTheme.textTertiary)
                        Spacer()
                    }
                    .padding(.vertical, 3)
                } else {
                    ForEach(subEntries) { child in
                        InspectorTreeEntryNode(
                            catalog: catalog,
                            navigation: navigation,
                            entry: child,
                            depth: depth + 1,
                            expandedDirs: $expandedDirs,
                            onDrillDown: onDrillDown,
                            onLoadDirectory: onLoadDirectory,
                            onOpenInMainBrowser: onOpenInMainBrowser,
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
