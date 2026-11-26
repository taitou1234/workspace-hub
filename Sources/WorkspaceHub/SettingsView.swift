import SwiftUI
import WorkspaceHubCore

struct SettingsView: View {
    @ObservedObject var catalog: IndexCatalogStore
    @Environment(\.dismiss) private var dismiss

    let onAddRoot: () -> Void
    let onUpdateRootMode: (ScanRoot, ScanRootMode) -> Void
    let onToggleRootEnabled: (ScanRoot) -> Void
    let onRemoveRoot: (ScanRoot) -> Void
    let onReauthorizeRoot: (ScanRoot) -> Void
    let onAddExclusionRule: (String, ExclusionKind) -> Void
    let onRemoveExclusionRule: (ExclusionRule) -> Void
    let onUpdateDoubleClick: (DoubleClickBehavior) -> Void
    let onToggleSkipCaches: (Bool) -> Void
    let onResetZoom: () -> Void
    let onOpenPrivacySettings: () -> Void

    @State private var newRulePattern: String = ""
    @State private var newRuleKind: ExclusionKind = .directoryName

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题栏
            HStack {
                Text("设置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)
                Spacer()
                HubIconButton(systemImage: "xmark", size: 26, iconSize: 12, helpText: "关闭设置") {
                    dismiss()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Rectangle().fill(HubTheme.hairlineBorder).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // 1. 扫描根目录
                    settingsSection(
                        title: "扫描根目录",
                        subtitle: "嵌套目录会自动按外层优先去重，绝不写入任何文件。若目录本身即单个工作区，请设为「自身模式」。"
                    ) {
                        HStack {
                            Spacer()
                            HubActionButton(
                                title: "添加根目录",
                                systemImage: "folder.badge.plus",
                                style: .primary,
                                helpText: "通过系统目录面板授权并添加扫描目录",
                                action: onAddRoot
                            )
                        }

                        if catalog.roots.isEmpty {
                            Text("暂未添加任何根目录")
                                .font(.system(size: 12))
                                .foregroundColor(HubTheme.textTertiary)
                                .padding(.vertical, 8)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(catalog.roots) { root in
                                    ScanRootRow(
                                        root: root,
                                        onToggleEnabled: { onToggleRootEnabled(root) },
                                        onChangeMode: { onUpdateRootMode(root, $0) },
                                        onReauthorize: { onReauthorizeRoot(root) },
                                        onRemove: { onRemoveRoot(root) }
                                    )
                                }
                            }
                        }
                    }

                    // 2. 构建缓存与自定义排除规则
                    settingsSection(
                        title: "排除规则与构建缓存",
                        subtitle: "排除规则同时适用于工作区统计与成品汇总。"
                    ) {
                        Toggle(
                            "自动跳过内置构建缓存目录（node_modules、.build、Dist、DerivedData、.git 等）",
                            isOn: Binding(
                                get: { catalog.settings.skipDefaultCaches },
                                set: { onToggleSkipCaches($0) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))

                        HStack(spacing: 8) {
                            Picker("", selection: $newRuleKind) {
                                ForEach(ExclusionKind.allCases, id: \.self) { kind in
                                    Text(kind.displayName).tag(kind)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 100)

                            AppKitTextField(
                                text: $newRulePattern,
                                placeholder: newRuleKind == .directoryName ? "输入目录名，如 coverage" : "输入完整绝对路径，如 /Users/...",
                                commitOnEndEditing: false,
                                onCommit: { val in
                                    guard !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                                    onAddExclusionRule(val, newRuleKind)
                                    newRulePattern = ""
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

                            HubActionButton(
                                title: "添加规则",
                                systemImage: "plus",
                                style: .secondary,
                                helpText: "添加自定义排除规则",
                                isDisabled: newRulePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ) {
                                onAddExclusionRule(newRulePattern, newRuleKind)
                                newRulePattern = ""
                            }
                        }

                        if !catalog.exclusionRules.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(catalog.exclusionRules) { rule in
                                    HStack(spacing: 8) {
                                        TagPill(text: rule.kind.displayName)
                                        Text(rule.pattern)
                                            .font(.system(size: 12))
                                            .foregroundColor(HubTheme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        HubIconButton(
                                            systemImage: "trash",
                                            size: 24,
                                            iconSize: 11.5,
                                            destructiveOnHover: true,
                                            helpText: "移除排除规则"
                                        ) {
                                            onRemoveExclusionRule(rule)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(HubTheme.cardBackground)
                                    )
                                }
                            }
                        }
                    }

                    // 3. 交互行为与缩放
                    settingsSection(title: "交互与视图偏好", subtitle: nil) {
                        HStack {
                            Text("双击工作区卡片时")
                                .font(.system(size: 12.5))
                                .foregroundColor(HubTheme.textPrimary)
                            Spacer()
                            Picker(
                                "",
                                selection: Binding(
                                    get: { catalog.settings.doubleClickBehavior },
                                    set: { onUpdateDoubleClick($0) }
                                )
                            ) {
                                ForEach(DoubleClickBehavior.allCases, id: \.self) { behavior in
                                    Text(behavior.displayName).tag(behavior)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 200)
                        }

                        HStack {
                            Text("界面缩放（⌘+ / ⌘- / ⌘0）")
                                .font(.system(size: 12.5))
                                .foregroundColor(HubTheme.textPrimary)
                            Spacer()
                            Text("\(Int((catalog.settings.uiScale * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(HubTheme.textSecondary)
                                .monospacedDigit()
                            HubActionButton(
                                title: "重置 100%",
                                style: .secondary,
                                helpText: "重置界面缩放为 100%",
                                isDisabled: abs(catalog.settings.uiScale - 1.0) < 0.01,
                                action: onResetZoom
                            )
                        }
                    }

                    // 4. 隐私权限受限目录与本地索引位置
                    settingsSection(title: "系统隐私与本地离线索引", subtitle: nil) {
                        if !catalog.restrictedPaths.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label("以下目录被 macOS 隐私权限拒绝读取", systemImage: "lock.shield")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(HubTheme.warningAmber)
                                    Spacer()
                                    HubActionButton(
                                        title: "打开系统隐私设置",
                                        systemImage: "arrow.up.forward",
                                        style: .secondary,
                                        helpText: "跳转至系统设置 -> 隐私与安全性",
                                        action: onOpenPrivacySettings
                                    )
                                }

                                ForEach(catalog.restrictedPaths) { restricted in
                                    Text(restricted.path)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(HubTheme.textSecondary)
                                        .lineLimit(1)
                                }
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
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("索引数据库（完全离线，绝不向被扫描目录写入文件）")
                                .font(.system(size: 11.5))
                                .foregroundColor(HubTheme.textSecondary)
                            Text(DatabaseStore.defaultDatabaseURL().path)
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.textTertiary)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 680, height: 560)
        .background(HubTheme.modalBackground)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func settingsSection<Content: View>(
        title: String,
        subtitle: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(HubTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.textTertiary)
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                )
        )
    }
}

/// 根目录行：注意移除按钮仅在鼠标悬停到按钮本身时变红，不因整行悬停变红
private struct ScanRootRow: View {
    let root: ScanRoot
    let onToggleEnabled: () -> Void
    let onChangeMode: (ScanRootMode) -> Void
    let onReauthorize: () -> Void
    let onRemove: () -> Void

    @State private var isRowHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { root.isEnabled }, set: { _ in onToggleEnabled() }))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help(root.isEnabled ? "停用该根目录" : "启用该根目录")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(root.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(HubTheme.textPrimary)
                    if root.bookmarkStale {
                        TagPill(text: "授权需刷新", color: HubTheme.warningAmber, background: HubTheme.warningAmber.opacity(0.14))
                    }
                }
                Text(root.path)
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if root.bookmarkStale {
                HubActionButton(title: "重新授权", style: .secondary, helpText: "刷新系统目录访问授权", action: onReauthorize)
            }

            Picker("", selection: Binding(get: { root.mode }, set: { onChangeMode($0) })) {
                ForEach(ScanRootMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 112)
            .help("切换扫描模式：子目录模式或自身模式")

            // 仅当鼠标悬停到该垃圾桶按钮本身时变红，不受整行悬停影响
            HubIconButton(
                systemImage: "trash",
                size: 26,
                iconSize: 12,
                destructiveOnHover: true,
                helpText: "移除此扫描根目录",
                action: onRemove
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isRowHovered ? HubTheme.cardHoverBackground : HubTheme.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                )
        )
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isRowHovered = hovering
            }
        }
    }
}
