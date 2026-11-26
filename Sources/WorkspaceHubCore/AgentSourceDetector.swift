import Foundation

public enum AgentSourceDetector {
    /// 通过工作区路径特征及目录内标记文件识别 Agent 来源（绝对只读，仅检查文件存在性）
    public static func detect(
        workspaceURL: URL,
        rootPath: String,
        topLevelEntryNames: Set<String>
    ) -> AgentSource {
        let lowerNames = Set(topLevelEntryNames.map { $0.lowercased() })
        let fullPathLower = workspaceURL.path.lowercased()
        let rootLower = rootPath.lowercased()

        // 1. 优先检查工作区内显式标记文件/目录
        if lowerNames.contains(".workbuddy") || lowerNames.contains("workbuddy.json") || lowerNames.contains(".workbuddy.json") {
            return .workBuddy
        }
        if lowerNames.contains(".codex") || lowerNames.contains("agents.md") || lowerNames.contains("codex.json") {
            return .codex
        }
        if lowerNames.contains(".qoder") || lowerNames.contains("qoder.json") || lowerNames.contains(".qoder.json") {
            return .qoder
        }

        // 2. 再检查工作区路径与所属根目录路径关键词
        let pathComponents = Set(
            workspaceURL.pathComponents.map { $0.lowercased() } +
            URL(fileURLWithPath: rootPath).pathComponents.map { $0.lowercased() }
        )

        if pathComponents.contains(where: { $0.contains("workbuddy") }) || fullPathLower.contains("workbuddy") || rootLower.contains("workbuddy") {
            return .workBuddy
        }
        if pathComponents.contains(where: { $0.contains("codex") }) || fullPathLower.contains("codex") || rootLower.contains("codex") {
            return .codex
        }
        if pathComponents.contains(where: { $0.contains("qoder") }) || fullPathLower.contains("qoder") || rootLower.contains("qoder") {
            return .qoder
        }

        return .other
    }
}
