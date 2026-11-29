import ACPWire
import Foundation
import os

/// Folders the user has let Foundation Models ACP read from disk, kept as security-scoped bookmarks
/// in the app container's defaults. The app's window adds and removes them; the
/// `--acp` process consults them whenever a tool needs the disk, so a grant made
/// while Zed is running applies to the next tool call.
///
/// Outside the App Sandbox (`swift test`, `swift run`) every folder counts as granted.
public enum FolderGrants {
    /// The granted folders, in the order they were added.
    public static var folders: [URL] {
        resolvedGrants().map(\.url)
    }

    /// Grants `folder`. Call with a URL the user just picked (e.g. from a file
    /// importer), while its security scope is still available.
    public static func add(_ folder: URL) throws {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let bookmark = try folder.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let path = folder.standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash
        var grants = resolvedGrants().filter { $0.path != path }
        grants.append(Grant(url: folder, path: path, bookmark: bookmark))
        store(grants)
        log.notice("granted \(path)")
    }

    public static func remove(_ folder: URL) {
        let path = folder.standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash
        store(resolvedGrants().filter { $0.path != path })
        log.notice("revoked \(path)")
    }

    /// Whether tools may read `path` from disk: true if a granted folder contains it,
    /// in which case that folder's security scope is started (once per process).
    static func covers(_ path: String) -> Bool {
        guard isSandboxed else { return true }
        let grants = resolvedGrants()
        let covering = grants.first { contains($0.path, path) }
        Access.shared.update(keeping: Set(grants.map(\.path)), starting: covering)
        if covering == nil {
            log.notice("\(path) is outside every granted folder (\(grants.map(\.path).joined(separator: ", ")))")
        }
        return covering != nil
    }

    /// Whether `path` is `folder` or inside it. Both are absolute; symlinks are
    /// resolved where the disk allows it.
    static func contains(_ folder: String, _ path: String) -> Bool {
        func normalized(_ path: String) -> [String] {
            let url = URL(filePath: path).standardizedFileURL
            return [url, url.resolvingSymlinksInPath()].map { $0.path(percentEncoded: false).trimmingTrailingSlash }
        }
        let folders = normalized(folder)
        return normalized(path).contains { candidate in
            folders.contains { candidate == $0 || candidate.hasPrefix($0 == "/" ? "/" : $0 + "/") }
        }
    }

    // MARK: - Storage

    private struct Grant: Sendable {
        let url: URL
        let path: String
        let bookmark: Data
    }

    private static let defaultsKey = "grantedFolders"
    private static let log = Log(category: "grants")
    private static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// Re-reads the bookmarks (another process may have changed them), refreshing any
    /// that went stale and dropping any that no longer resolve.
    private static func resolvedGrants() -> [Grant] {
        let defaults = UserDefaults.standard
        let stored = defaults.array(forKey: defaultsKey) as? [Data] ?? []
        var grants: [Grant] = []
        var changed = false
        for bookmark in stored {
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale) else {
                log.error("dropping a folder grant that no longer resolves")
                changed = true
                continue
            }
            var current = bookmark
            if isStale,
                let refreshed = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
            {
                current = refreshed
                changed = true
            }
            grants.append(Grant(url: url, path: url.standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash, bookmark: current))
        }
        if changed {
            store(grants)
        }
        return grants
    }

    private static func store(_ grants: [Grant]) {
        UserDefaults.standard.set(grants.map(\.bookmark), forKey: defaultsKey)
    }

    /// The security scopes this process has started, keyed by folder path. Scopes stay
    /// open for the life of the process, and close when their grant is removed.
    private final class Access: Sendable {
        static let shared = Access()
        private let started = OSAllocatedUnfairLock(initialState: [String: URL]())

        func update(keeping granted: Set<String>, starting grant: Grant?) {
            started.withLock { started in
                for (path, url) in started where !granted.contains(path) {
                    url.stopAccessingSecurityScopedResource()
                    started[path] = nil
                }
                if let grant, started[grant.path] == nil, grant.url.startAccessingSecurityScopedResource() {
                    started[grant.path] = grant.url
                }
            }
        }
    }
}
