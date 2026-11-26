import AppKit
import SwiftUI

// MARK: - 悬停交互修饰器

struct HubHoverModifier: ViewModifier {
    let cornerRadius: CGFloat
    let normalBackground: Color
    let hoverBackground: Color
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? hoverBackground : normalBackground)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .onHover { hovering in
                withAnimation(HubTheme.hoverEase) {
                    isHovered = hovering
                }
            }
    }
}

extension View {
    func hubHoverSurface(
        cornerRadius: CGFloat = 6,
        normal: Color = .clear,
        hover: Color = Color.white.opacity(0.07)
    ) -> some View {
        modifier(HubHoverModifier(cornerRadius: cornerRadius, normalBackground: normal, hoverBackground: hover))
    }
}

// MARK: - 基础按钮与图标按钮

enum HubButtonRoleStyle {
    case secondary
    case primary
    case destructive
}

struct HubActionButton: View {
    let title: String
    var systemImage: String? = nil
    var style: HubButtonRoleStyle = .secondary
    var helpText: String
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(foregroundColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }

    private var foregroundColor: Color {
        switch style {
        case .primary: return .white
        case .secondary: return HubTheme.textPrimary
        case .destructive: return isHovered ? HubTheme.dangerRed : HubTheme.textSecondary
        }
    }

    private var backgroundColor: Color {
        switch style {
        case .primary:
            return isHovered ? HubTheme.accentBlue.opacity(0.95) : HubTheme.accentBlue.opacity(0.82)
        case .secondary:
            return isHovered ? Color.white.opacity(0.11) : Color.white.opacity(0.06)
        case .destructive:
            return isHovered ? HubTheme.dangerRed.opacity(0.16) : Color.white.opacity(0.05)
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary: return HubTheme.accentBlue
        case .secondary: return HubTheme.hairlineBorder
        case .destructive: return isHovered ? HubTheme.dangerRed.opacity(0.45) : HubTheme.hairlineBorder
        }
    }
}

struct HubIconButton: View {
    let systemImage: String
    var isActive: Bool = false
    var size: CGFloat = 28
    var iconSize: CGFloat = 13
    var destructiveOnHover: Bool = false
    var helpText: String
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundColor(iconColor)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isActive ? HubTheme.accentBlue.opacity(0.45) : Color.clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { hovering in
            withAnimation(HubTheme.hoverEase) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }

    private var iconColor: Color {
        if destructiveOnHover && isHovered {
            return HubTheme.dangerRed
        }
        if isActive {
            return HubTheme.accentBlue
        }
        return isHovered ? HubTheme.textPrimary : HubTheme.textSecondary
    }

    private var backgroundColor: Color {
        if destructiveOnHover && isHovered {
            return HubTheme.dangerRed.opacity(0.15)
        }
        if isActive {
            return HubTheme.accentBlue.opacity(0.16)
        }
        return isHovered ? Color.white.opacity(0.08) : .clear
    }
}

// MARK: - 深色内凹分段切换器（matchedGeometryEffect 滑块）

struct RecessedSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var systemImage: ((Option) -> String)? = nil
    var helpText: ((Option) -> String)? = nil

    @Namespace private var pillNamespace
    @State private var hoveredOption: Option?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                let hovered = hoveredOption == option
                Button {
                    withAnimation(HubTheme.quickSpring) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let systemImage {
                            Image(systemName: systemImage(option))
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(title(option))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(selected ? HubTheme.textPrimary : (hovered ? HubTheme.textPrimary.opacity(0.85) : HubTheme.textSecondary))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                                )
                                .matchedGeometryEffect(id: "recessed_segment_pill", in: pillNamespace)
                        } else if hovered {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(0.05))
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isHovering in
                    withAnimation(HubTheme.hoverEase) {
                        hoveredOption = isHovering ? option : (hoveredOption == option ? nil : hoveredOption)
                    }
                }
                .help(helpText?(option) ?? title(option))
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(HubTheme.recessedWellBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(HubTheme.hairlineBorder, lineWidth: 1)
                )
        )
    }
}

// MARK: - 克制标签胶囊（单卡严格不超过 2 个）

struct TagPill: View {
    let text: String
    var color: Color = HubTheme.textSecondary
    var background: Color = Color.white.opacity(0.07)

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                Capsule(style: .continuous)
                    .fill(background)
            )
    }
}

// MARK: - 可复用原生 NSTextField 封装（支持切换工作区不重建 + 失焦/回车自动提交）

struct AppKitTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 12.5
    var commitOnEndEditing: Bool = true
    var onCommit: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        field.textColor = NSColor(white: 0.92, alpha: 1.0)
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor(white: 0.44, alpha: 1.0),
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular)
            ]
        )
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.currentEditor() == nil && nsView.stringValue != text {
            nsView.stringValue = text
        } else if context.coordinator.forceSyncFromModel {
            context.coordinator.forceSyncFromModel = false
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AppKitTextField
        var forceSyncFromModel = false

        init(_ parent: AppKitTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let val = field.stringValue
            parent.text = val
            if parent.commitOnEndEditing {
                parent.onCommit?(val)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onCommit?(control.stringValue)
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

// MARK: - 可编程聚焦原生搜索框（支持 ⌘F 聚焦）

struct AppKitSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusTrigger: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        field.textColor = NSColor(white: 0.92, alpha: 1.0)
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor(white: 0.45, alpha: 1.0),
                .font: NSFont.systemFont(ofSize: 12.5, weight: .regular)
            ]
        )
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AppKitSearchField
        var lastFocusTrigger = 0

        init(_ parent: AppKitSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if !parent.text.isEmpty {
                    parent.text = ""
                    control.stringValue = ""
                } else {
                    control.window?.makeFirstResponder(nil)
                }
                return true
            }
            return false
        }
    }
}
