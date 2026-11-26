import AppKit
import Quartz

private final class QuickLookItemWrapper: NSObject, QLPreviewItem {
    let url: URL

    init(url: URL) {
        self.url = url
        super.init()
    }

    var previewItemURL: URL! { url }
    var previewItemTitle: String! { url.lastPathComponent }
}

/// 自托管 NSWindow + QLPreviewView 预览控制器，彻底避免 QLPreviewPanel.shared() 弹出空白条
@MainActor
final class QuickLookController: NSObject, NSWindowDelegate {
    static let shared = QuickLookController()

    private var previewWindow: NSWindow?
    private var previewView: QLPreviewView?
    private var currentURL: URL?

    var isVisible: Bool {
        previewWindow?.isVisible == true
    }

    @discardableResult
    func togglePreview(url: URL) -> Bool {
        if isVisible && currentURL?.standardizedFileURL.path == url.standardizedFileURL.path {
            close()
            return true
        }
        return preview(url: url)
    }

    @discardableResult
    func preview(url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return false
        }
        ensureWindow()
        currentURL = url
        guard let window = previewWindow, let view = previewView else { return false }

        window.title = url.lastPathComponent
        view.previewItem = QuickLookItemWrapper(url: url)
        view.refreshPreviewItem()

        if !window.isVisible {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func close() {
        previewView?.previewItem = nil
        previewWindow?.orderOut(nil)
    }

    private func ensureWindow() {
        if previewWindow != nil { return }

        let contentRect = NSRect(x: 0, y: 0, width: 880, height: 640)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 360)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1.0)
        window.delegate = self

        let qlView = QLPreviewView(frame: contentRect, style: .normal)
        qlView?.autoresizingMask = [.width, .height]
        qlView?.autostarts = true

        if let qlView {
            window.contentView = qlView
        }

        self.previewWindow = window
        self.previewView = qlView
    }

    func windowWillClose(_ notification: Notification) {
        previewView?.previewItem = nil
    }
}
