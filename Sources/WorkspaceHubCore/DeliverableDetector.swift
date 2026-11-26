import Foundation

public enum DeliverableDetector {
    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "webm", "mkv"
    ]

    private static let documentExtensions: Set<String> = [
        "pdf", "pptx", "ppt", "docx", "doc", "xlsx", "xls", "pages", "key", "numbers", "epub", "rtf"
    ]

    private static let webExtensions: Set<String> = [
        "html", "htm"
    ]

    private static let otherDeliverableExtensions: Set<String> = [
        "glb", "gltf", "usdz", "zip", "dmg", "pkg", "ipa", "apk"
    ]

    public static func deliverableKind(forExtension ext: String) -> DeliverableKind? {
        let lower = ext.lowercased()
        if videoExtensions.contains(lower) { return .video }
        if documentExtensions.contains(lower) { return .document }
        if webExtensions.contains(lower) { return .web }
        if otherDeliverableExtensions.contains(lower) { return .other }
        return nil
    }

    public static func isDeliverable(fileName: String) -> Bool {
        guard !fileName.hasPrefix(".") else { return false }
        let ext = URL(fileURLWithPath: fileName).pathExtension
        return deliverableKind(forExtension: ext) != nil
    }

    /// 按规范路径去重成品文件，保留最新或首次命中项
    public static func deduplicate(_ artifacts: [DeliverableArtifact]) -> [DeliverableArtifact] {
        var seen = Set<String>()
        var result: [DeliverableArtifact] = []
        result.reserveCapacity(artifacts.count)

        for item in artifacts {
            let canonical = URL(fileURLWithPath: item.path).standardizedFileURL.path
            if seen.insert(canonical).inserted {
                result.append(item)
            }
        }
        return result
    }
}
