import Foundation

public enum CategoryClassifier {
    private static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx",
        "md", "markdown", "txt", "rtf", "rtfd", "pages", "key", "numbers",
        "csv", "tsv", "epub", "org", "tex"
    ]

    private static let imageAndDesignExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "tiff", "tif",
        "heic", "heif", "ico", "icns", "psd", "ai", "fig", "sketch",
        "xd", "raw", "dng", "eps", "afdesign", "afphoto"
    ]

    private static let codeExtensions: Set<String> = [
        "swift", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx",
        "rs", "go", "java", "kt", "kts", "c", "cc", "cpp", "cxx", "h", "hpp",
        "cs", "rb", "php", "html", "htm", "css", "scss", "sass", "less",
        "json", "yaml", "yml", "toml", "xml", "sh", "bash", "zsh", "fish",
        "sql", "vue", "svelte", "astro", "m", "mm", "r", "jl", "lua", "dart",
        "pl", "ex", "exs", "erl", "hs", "scala", "clj", "zig", "nim",
        "dockerfile", "makefile", "gradle", "cmake", "lock", "app", "bundle"
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "mkv", "avi", "webm", "m4v", "flv", "wmv", "mpg", "mpeg", "prores"
    ]

    private static let threeDExtensions: Set<String> = [
        "glb", "gltf", "obj", "fbx", "usdz", "usda", "usdc", "usd",
        "stl", "blend", "dae", "ply", "3ds", "step", "stp", "iges", "igs",
        "c4d", "ma", "mb", "reality", "scn", "scnassets"
    ]

    public enum Bucket: Hashable {
        case documents
        case imagesAndDesign
        case code
        case video
        case threeD
        case unrecognized

        var category: WorkspaceCategory? {
            switch self {
            case .documents: return .documents
            case .imagesAndDesign: return .imagesAndDesign
            case .code: return .code
            case .video: return .video
            case .threeD: return .threeD
            case .unrecognized: return nil
            }
        }
    }

    public static func bucket(forExtension ext: String, fileName: String = "") -> Bucket {
        let lowerExt = ext.lowercased()
        let lowerName = fileName.lowercased()

        if lowerExt.isEmpty {
            if lowerName == "dockerfile" || lowerName == "makefile" || lowerName == "rakefile" || lowerName == "gemfile" || lowerName == "podfile" {
                return .code
            }
            if lowerName == "readme" || lowerName == "license" || lowerName == "changelog" {
                return .documents
            }
            return .unrecognized
        }

        if videoExtensions.contains(lowerExt) { return .video }
        if threeDExtensions.contains(lowerExt) { return .threeD }
        if imageAndDesignExtensions.contains(lowerExt) { return .imagesAndDesign }
        if documentExtensions.contains(lowerExt) { return .documents }
        if codeExtensions.contains(lowerExt) { return .code }
        return .unrecognized
    }

    /// 分类规则：无文件为空目录；单一类型数量占比 >= 60% 归入对应分类；否则为混合项目。
    public static func classify(totalFileCount: Int, bucketCounts: [Bucket: Int]) -> WorkspaceCategory {
        guard totalFileCount > 0 else {
            return .empty
        }

        let candidates: [(WorkspaceCategory, Int)] = [
            (.documents, bucketCounts[.documents, default: 0]),
            (.imagesAndDesign, bucketCounts[.imagesAndDesign, default: 0]),
            (.code, bucketCounts[.code, default: 0]),
            (.video, bucketCounts[.video, default: 0]),
            (.threeD, bucketCounts[.threeD, default: 0])
        ]

        guard let top = candidates.max(by: { $0.1 < $1.1 }), top.1 > 0 else {
            return .mixed
        }

        let ratio = Double(top.1) / Double(totalFileCount)
        if ratio >= 0.60 {
            return top.0
        }
        return .mixed
    }
}
