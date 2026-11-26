import AppKit
import SwiftUI
import WorkspaceHubCore

enum HubTheme {
    // 多层级深灰黑（克制明度差，不做纯黑）
    static let windowBackground = Color(nsColor: NSColor(calibratedWhite: 0.075, alpha: 1.0))
    static let sidebarBackground = Color(nsColor: NSColor(calibratedWhite: 0.092, alpha: 1.0))
    static let contentBackground = Color(nsColor: NSColor(calibratedWhite: 0.106, alpha: 1.0))
    static let inspectorBackground = Color(nsColor: NSColor(calibratedWhite: 0.094, alpha: 1.0))
    static let cardBackground = Color(nsColor: NSColor(calibratedWhite: 0.132, alpha: 1.0))
    static let cardHoverBackground = Color(nsColor: NSColor(calibratedWhite: 0.156, alpha: 1.0))
    static let cardSelectedBackground = Color(nsColor: NSColor(calibratedRed: 0.145, green: 0.175, blue: 0.225, alpha: 1.0))
    static let recessedWellBackground = Color(nsColor: NSColor(calibratedWhite: 0.068, alpha: 1.0))
    static let modalBackground = Color(nsColor: NSColor(calibratedWhite: 0.112, alpha: 1.0))

    static let hairlineBorder = Color.white.opacity(0.08)
    static let strongBorder = Color.white.opacity(0.14)
    static let selectedBorder = Color(nsColor: NSColor(calibratedRed: 0.32, green: 0.56, blue: 0.96, alpha: 0.85))
    static let accentBlue = Color(nsColor: NSColor(calibratedRed: 0.34, green: 0.60, blue: 0.98, alpha: 1.0))
    static let warningAmber = Color(nsColor: NSColor(calibratedRed: 0.92, green: 0.68, blue: 0.24, alpha: 1.0))
    static let successGreen = Color(nsColor: NSColor(calibratedRed: 0.28, green: 0.74, blue: 0.48, alpha: 1.0))
    static let dangerRed = Color(nsColor: NSColor(calibratedRed: 0.90, green: 0.34, blue: 0.34, alpha: 1.0))

    static let textPrimary = Color.white.opacity(0.92)
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)

    static let quickSpring = Animation.spring(response: 0.24, dampingFraction: 0.88)
    static let hoverEase = Animation.easeOut(duration: 0.12)
}

enum HubFormatters {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .short
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static func relativeDate(_ date: Date?) -> String {
        guard let date else { return "时间未知" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    static func fullDateTime(_ date: Date?) -> String {
        guard let date else { return "无时间戳" }
        return dateTimeFormatter.string(from: date)
    }

    static func fileSize(_ bytes: Int64?) -> String {
        guard let bytes else { return "—" }
        return byteFormatter.string(fromByteCount: bytes)
    }

    static func statusColor(_ status: ProgressStatus) -> Color {
        switch status {
        case .none: return HubTheme.textTertiary
        case .inProgress: return HubTheme.accentBlue
        case .pendingReview: return HubTheme.warningAmber
        case .completed: return HubTheme.successGreen
        }
    }
}
