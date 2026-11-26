import Foundation

public struct BookmarkResolutionResult: Sendable {
    public let url: URL
    public let isStale: Bool
    public let isSecurityScoped: Bool
    public let refreshedBookmarkData: Data?
}

public final class BookmarkManager: Sendable {
    public init() {}

    /// 为用户选定的目录创建持久化 Bookmark（优先 Security-Scoped Bookmark，失败时回退标准读权限 Bookmark）
    public func createBookmark(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            return try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    /// 解析保存的 Bookmark；若已过期（stale），自动刷新返回最新数据
    public func resolveBookmark(_ data: Data) throws -> BookmarkResolutionResult {
        var isStale = false
        var securityScoped = true
        let resolvedURL: URL

        do {
            resolvedURL = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            securityScoped = false
            isStale = false
            resolvedURL = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        }

        let refreshedData: Data?
        if isStale {
            refreshedData = try? createBookmark(for: resolvedURL)
        } else {
            refreshedData = nil
        }

        return BookmarkResolutionResult(
            url: resolvedURL,
            isStale: isStale,
            isSecurityScoped: securityScoped,
            refreshedBookmarkData: refreshedData
        )
    }

    /// 在受保护的 Security-Scoped 资源访问生命周期内执行只读操作
    public func withAccessibleRoots<T>(_ roots: [ScanRoot], body: (_ resolvedRoots: [ScanRoot]) -> T) -> T {
        var activeURLs: [URL] = []
        var updatedRoots: [ScanRoot] = []
        updatedRoots.reserveCapacity(roots.count)

        for var root in roots {
            if let data = root.bookmarkData, let resolution = try? resolveBookmark(data) {
                if resolution.isSecurityScoped {
                    if resolution.url.startAccessingSecurityScopedResource() {
                        activeURLs.append(resolution.url)
                    }
                }
                if let refreshed = resolution.refreshedBookmarkData {
                    root.bookmarkData = refreshed
                }
                root.bookmarkStale = resolution.isStale
                updatedRoots.append(ScanRoot(
                    id: root.id,
                    path: resolution.url.path,
                    mode: root.mode,
                    bookmarkData: root.bookmarkData,
                    isEnabled: root.isEnabled,
                    addedAt: root.addedAt,
                    bookmarkStale: root.bookmarkStale
                ))
            } else {
                updatedRoots.append(root)
            }
        }

        defer {
            for url in activeURLs {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return body(updatedRoots)
    }
}
