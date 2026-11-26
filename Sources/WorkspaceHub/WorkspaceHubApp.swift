import AppKit
import SwiftUI
import WorkspaceHubCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let window = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
                window.makeKeyAndOrderFront(nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct WorkspaceHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup("Workspace Hub") {
            MainSplitRootView(
                coordinator: coordinator,
                catalog: coordinator.catalog,
                navigation: coordinator.navigation
            )
            .frame(minWidth: 860, minHeight: 580)
            .background(WindowAccessor { window in
                if appDelegate.mainWindow !== window {
                    appDelegate.mainWindow = window
                    window.setContentSize(NSSize(width: 1400, height: 900))
                    window.minSize = NSSize(width: 860, height: 580)
                    window.center()
                    window.titleVisibility = .hidden
                    window.titlebarAppearsTransparent = true
                    window.isReleasedWhenClosed = false
                    window.backgroundColor = NSColor(calibratedWhite: 0.075, alpha: 1.0)
                    window.appearance = NSAppearance(named: .darkAqua)
                }
            })
            .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("设置...") {
                    coordinator.navigation.isSettingsPresented = true
                }
            }
            CommandGroup(after: .sidebar) {
                Button(coordinator.navigation.isSidebarVisible ? "隐藏侧栏" : "显示侧栏") {
                    withAnimation(HubTheme.quickSpring) {
                        coordinator.navigation.isSidebarVisible.toggle()
                    }
                }
                Button(coordinator.navigation.isInspectorVisible ? "隐藏详情面板" : "显示详情面板") {
                    withAnimation(HubTheme.quickSpring) {
                        coordinator.navigation.isInspectorVisible.toggle()
                    }
                }
                Divider()
                Button("实际大小 (100%)") {
                    coordinator.resetZoom()
                }
            }
        }
    }
}

private struct MainSplitRootView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var catalog: IndexCatalogStore
    @ObservedObject var navigation: NavigationSelectionStore

    @State private var dragStartSidebarWidth: CGFloat? = nil
    @State private var liveSidebarWidth: CGFloat? = nil
    @State private var isSidebarDividerHovered = false
    @State private var isSidebarCursorPushed = false

    @State private var dragStartInspectorWidth: CGFloat? = nil
    @State private var isDividerHovered = false
    @State private var isInspectorCursorPushed = false

    private var filteredWorkspaces: [WorkspaceRecord] {
        WorkspaceQueryEngine.filterAndSort(
            workspaces: catalog.workspaces,
            destination: navigation.destination,
            searchQuery: navigation.searchQuery,
            filter: navigation.filterCriteria,
            sort: navigation.sortOption
        )
    }

    private var filteredDeliverables: [DeliverableArtifact] {
        WorkspaceQueryEngine.filterDeliverables(
            catalog.deliverables,
            kindFilter: navigation.deliverableKindFilter.kind,
            searchQuery: navigation.searchQuery,
            workspacesByPath: catalog.workspacesByPath
        )
    }

    private var currentResultCount: Int {
        navigation.destination == .deliverables ? filteredDeliverables.count : filteredWorkspaces.count
    }

    var body: some View {
        let uiScale = CGFloat(catalog.settings.uiScale)

        GeometryReader { geo in
            let logicalWidth = geo.size.width / uiScale
            let logicalHeight = geo.size.height / uiScale

            ZStack {
                HStack(spacing: 0) {
                    if navigation.isSidebarVisible {
                        let currentSidebarWidth = liveSidebarWidth ?? CGFloat(catalog.settings.sidebarWidth)
                        SidebarView(
                            catalog: catalog,
                            navigation: navigation,
                            scanProgress: coordinator.scanProgress,
                            width: currentSidebarWidth,
                            onAddRoot: { coordinator.addRootViaOpenPanel() },
                            onToggleRootMode: { root in
                                let nextMode: ScanRootMode = root.mode == .subdirectories ? .selfDirectory : .subdirectories
                                coordinator.updateRootMode(root, mode: nextMode)
                            },
                            onToggleSectionCollapsed: { coordinator.toggleSidebarSectionCollapsed($0) },
                            onToggleSectionHidden: { coordinator.toggleSidebarSectionHidden($0) },
                            onMoveSection: { coordinator.moveSidebarSection($0, offset: $1) },
                            onToggleCategoryHidden: { coordinator.toggleSidebarCategoryHidden($0) },
                            onToggleSourceHidden: { coordinator.toggleSidebarSourceHidden($0) },
                            onResetSidebarCustomization: {
                                liveSidebarWidth = nil
                                coordinator.resetSidebarCustomization()
                            },
                            onOpenSettings: { navigation.isSettingsPresented = true },
                            onOpenPrivacySettings: { coordinator.openSystemPrivacySettings() },
                            onCollapseSidebar: {
                                withAnimation(HubTheme.quickSpring) {
                                    navigation.isSidebarVisible = false
                                }
                            }
                        )
                        .transition(.move(edge: .leading).combined(with: .opacity))

                        sidebarResizeDivider(uiScale: uiScale)
                    }

                    // 中间主内容区
                    VStack(spacing: 0) {
                        TopToolbarView(
                            navigation: navigation,
                            scanProgress: coordinator.scanProgress,
                            resultCount: currentResultCount,
                            uiScale: uiScale,
                            onRefresh: { Task { await coordinator.rescanAll() } },
                            onOpenSettings: { navigation.isSettingsPresented = true }
                        )

                        ErrorBannerView(scanProgress: coordinator.scanProgress)

                        WorkspaceContentView(
                            catalog: catalog,
                            navigation: navigation,
                            filteredWorkspaces: filteredWorkspaces,
                            filteredDeliverables: filteredDeliverables,
                            onSelectWorkspace: { coordinator.selectWorkspace($0) },
                            onDoubleClickWorkspace: { coordinator.handleCardDoubleClick($0) },
                            onOpenWorkspaceInApp: { wsPath, dirPath in
                                coordinator.openWorkspaceInApp(wsPath, directoryPath: dirPath)
                            },
                            onNavigateBrowser: { dirPath in
                                navigation.navigateBrowser(to: dirPath)
                            },
                            onExitBrowser: {
                                navigation.exitWorkspaceBrowser()
                            },
                            onLoadDirectory: { dirPath in
                                coordinator.loadDirectoryEntries(for: dirPath)
                            },
                            onToggleTrack: { coordinator.toggleTracking(for: $0) },
                            onOpenInFinder: { coordinator.openInFinder($0) },
                            onRevealInFinder: { coordinator.revealInFinder($0) },
                            onOpenWithDefaultApp: { coordinator.openWithDefaultApp($0) },
                            onPreviewQuickLook: { coordinator.previewWithQuickLook($0) },
                            onCopyPath: { coordinator.copyPath($0) },
                            onSelectDeliverable: { coordinator.selectDeliverable($0) },
                            onAddRoot: { coordinator.addRootViaOpenPanel() },
                            onResetFilters: {
                                navigation.searchQuery = ""
                                navigation.filterCriteria.reset()
                            }
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 宽窗模式（>= 1240pt）：三栏并排 + 可拖拽调宽分隔条
                    if !navigation.isCompactWidth && navigation.isInspectorVisible {
                        inspectorResizeDivider(uiScale: uiScale)
                        inspectorViewInstance
                            .frame(width: navigation.inspectorWidth)
                    }
                }
                .frame(width: logicalWidth, height: logicalHeight)
                .scaleEffect(uiScale, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)

                // 窄窗模式（< 1240pt）：手动打开详情时作为标题栏下方浮层展示，绝不遮挡顶部控件
                if navigation.isCompactWidth && navigation.isInspectorVisible {
                    VStack(spacing: 0) {
                        Spacer()
                            .frame(height: 44 * uiScale)

                        ZStack(alignment: .trailing) {
                            Color.black.opacity(0.32)
                                .onTapGesture {
                                    withAnimation(HubTheme.quickSpring) {
                                        navigation.isInspectorVisible = false
                                    }
                                }

                            inspectorViewInstance
                                .frame(width: min(360, logicalWidth * 0.85))
                                .frame(height: max(300, logicalHeight - 44))
                                .scaleEffect(uiScale, anchor: .topTrailing)
                                .frame(
                                    width: min(360, logicalWidth * 0.85) * uiScale,
                                    height: max(300, logicalHeight - 44) * uiScale,
                                    alignment: .topTrailing
                                )
                                .overlay(alignment: .leading) {
                                    Rectangle()
                                        .fill(HubTheme.strongBorder)
                                        .frame(width: 1)
                                }
                                .shadow(color: Color.black.opacity(0.28), radius: 14, x: -4, y: 0)
                        }
                    }
                    .transition(.opacity)
                }

                // 缩放浮层提示（⌘+ / ⌘- / ⌘0）
                if let zoomText = navigation.zoomHudText {
                    VStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .semibold))
                            Text("界面缩放 \(zoomText)")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                        }
                        .foregroundColor(HubTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(
                            Capsule(style: .continuous)
                                .fill(HubTheme.modalBackground.opacity(0.95))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(HubTheme.strongBorder, lineWidth: 1)
                                )
                        )
                        .padding(.bottom, 54)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }

                // 轻量操作反馈 Toast
                if let toast = navigation.toastMessage {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HubTheme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(HubTheme.cardBackground.opacity(0.96))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(HubTheme.strongBorder, lineWidth: 1)
                                    )
                            )
                            .padding(.bottom, 18)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                navigation.handleWindowWidthChange(geo.size.width)
            }
            .onChange(of: geo.size.width) { newWidth in
                navigation.handleWindowWidthChange(newWidth)
            }
        }
        .background(HubTheme.windowBackground)
        .sheet(isPresented: $navigation.isSettingsPresented) {
            SettingsView(
                catalog: catalog,
                onAddRoot: { coordinator.addRootViaOpenPanel() },
                onUpdateRootMode: { coordinator.updateRootMode($0, mode: $1) },
                onToggleRootEnabled: { coordinator.toggleRootEnabled($0) },
                onRemoveRoot: { coordinator.removeRoot($0) },
                onReauthorizeRoot: { coordinator.reauthorizeRoot($0) },
                onAddExclusionRule: { coordinator.addExclusionRule(pattern: $0, kind: $1) },
                onRemoveExclusionRule: { coordinator.removeExclusionRule($0) },
                onUpdateDoubleClick: { behavior in
                    coordinator.updateSettings { $0.doubleClickBehavior = behavior }
                },
                onToggleSkipCaches: { skip in
                    coordinator.updateSettings({ $0.skipDefaultCaches = skip }, triggerRescan: true)
                },
                onResetZoom: { coordinator.resetZoom() },
                onOpenPrivacySettings: { coordinator.openSystemPrivacySettings() }
            )
        }
    }

    private var inspectorViewInstance: some View {
        InspectorView(
            catalog: catalog,
            navigation: navigation,
            onSaveWorkflow: { path, alias, status, note, tracked in
                coordinator.updateWorkflow(
                    for: path,
                    alias: alias,
                    progressStatus: status,
                    note: note,
                    isTracked: tracked
                )
            },
            onMarkChangesRead: { coordinator.markChangesRead(for: $0) },
            onLoadDirectory: { coordinator.loadDirectoryEntries(for: $0) },
            onOpenInMainBrowser: { wsPath, dirPath in
                coordinator.openWorkspaceInApp(wsPath, directoryPath: dirPath)
            },
            onOpenInFinder: { coordinator.openInFinder($0) },
            onRevealInFinder: { coordinator.revealInFinder($0) },
            onOpenWithDefaultApp: { coordinator.openWithDefaultApp($0) },
            onPreviewQuickLook: { coordinator.previewWithQuickLook($0) },
            onCopyPath: { coordinator.copyPath($0) }
        )
    }

    private func sidebarResizeDivider(uiScale: CGFloat) -> some View {
        Rectangle()
            .fill(isSidebarDividerHovered ? HubTheme.accentBlue.opacity(0.6) : HubTheme.hairlineBorder)
            .frame(width: isSidebarDividerHovered ? 2 : 1)
            .padding(.horizontal, 1)
            .contentShape(Rectangle())
            .onHover { hovering in
                isSidebarDividerHovered = hovering
                if hovering && !isSidebarCursorPushed {
                    NSCursor.resizeLeftRight.push()
                    isSidebarCursorPushed = true
                } else if !hovering && isSidebarCursorPushed {
                    NSCursor.pop()
                    isSidebarCursorPushed = false
                }
            }
            .onDisappear {
                if isSidebarCursorPushed {
                    NSCursor.pop()
                    isSidebarCursorPushed = false
                }
                isSidebarDividerHovered = false
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartSidebarWidth == nil {
                            dragStartSidebarWidth = liveSidebarWidth ?? CGFloat(catalog.settings.sidebarWidth)
                        }
                        let base = dragStartSidebarWidth ?? CGFloat(catalog.settings.sidebarWidth)
                        let scaledDelta = value.translation.width / max(uiScale, 0.5)
                        liveSidebarWidth = min(max(base + scaledDelta, 190), 340)
                    }
                    .onEnded { _ in
                        if let finalWidth = liveSidebarWidth {
                            coordinator.updateSidebarWidth(finalWidth)
                        }
                        dragStartSidebarWidth = nil
                    }
            )
    }

    private func inspectorResizeDivider(uiScale: CGFloat) -> some View {
        Rectangle()
            .fill(isDividerHovered ? HubTheme.accentBlue.opacity(0.6) : HubTheme.hairlineBorder)
            .frame(width: isDividerHovered ? 2 : 1)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .onHover { hovering in
                isDividerHovered = hovering
                if hovering && !isInspectorCursorPushed {
                    NSCursor.resizeLeftRight.push()
                    isInspectorCursorPushed = true
                } else if !hovering && isInspectorCursorPushed {
                    NSCursor.pop()
                    isInspectorCursorPushed = false
                }
            }
            .onDisappear {
                if isInspectorCursorPushed {
                    NSCursor.pop()
                    isInspectorCursorPushed = false
                }
                isDividerHovered = false
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartInspectorWidth == nil {
                            dragStartInspectorWidth = navigation.inspectorWidth
                        }
                        let base = dragStartInspectorWidth ?? navigation.inspectorWidth
                        let scaledDelta = value.translation.width / max(uiScale, 0.5)
                        let next = base - scaledDelta
                        navigation.inspectorWidth = min(max(next, 280), 460)
                    }
                    .onEnded { _ in
                        dragStartInspectorWidth = nil
                    }
            )
    }
}

private struct ErrorBannerView: View {
    @ObservedObject var scanProgress: ScanProgressStore

    var body: some View {
        if let error = scanProgress.errorMessage, !error.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.dangerRed)
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.textPrimary)
                    .lineLimit(2)
                Spacer()
                HubIconButton(systemImage: "xmark", size: 20, iconSize: 10, helpText: "关闭错误提示") {
                    scanProgress.errorMessage = nil
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(HubTheme.dangerRed.opacity(0.14))
            .overlay(alignment: .bottom) {
                Rectangle().fill(HubTheme.dangerRed.opacity(0.35)).frame(height: 1)
            }
        }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                onWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
