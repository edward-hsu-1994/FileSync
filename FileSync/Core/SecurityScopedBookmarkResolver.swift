//
//  SecurityScopedBookmarkResolver.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Resolves macOS security-scoped bookmarks, manages scoped resource access lifetimes,
/// and regenerates stale bookmark data when needed.
nonisolated enum SecurityScopedBookmarkResolver: Sendable {
    /// Represents a resolved URL and any active security-scoped resource access state.
    struct ResolvedAccess: Sendable {
        let url: URL
        let isSecurityScoped: Bool
        let refreshedBookmark: Data?
        let didResolveFromBookmark: Bool
    }

    /// Resolves `bookmark` (if provided) with `.withSecurityScope`, begins security-scoped access,
    /// and regenerates `refreshedBookmark` if `bookmarkDataIsStale` is `true`.
    /// Falls back to `URL(fileURLWithPath: path)` when `bookmark` is `nil` or fails to resolve.
    static func resolveAndStartAccess(path: String, bookmark: Data?) -> ResolvedAccess {
        if let bookmarkData = bookmark {
            var isStale = false
            if let resolvedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                let isAccessing = resolvedURL.startAccessingSecurityScopedResource()
                var refreshed: Data?
                if isStale {
                    refreshed = try? resolvedURL.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                }
                return ResolvedAccess(
                    url: resolvedURL,
                    isSecurityScoped: isAccessing,
                    refreshedBookmark: refreshed,
                    didResolveFromBookmark: true
                )
            }
        }

        return ResolvedAccess(
            url: URL(fileURLWithPath: path),
            isSecurityScoped: false,
            refreshedBookmark: nil,
            didResolveFromBookmark: false
        )
    }

    /// Balances `startAccessingSecurityScopedResource()` if this `ResolvedAccess` acquired scoped access.
    static func stopAccess(_ access: ResolvedAccess) {
        if access.isSecurityScoped {
            access.url.stopAccessingSecurityScopedResource()
        }
    }

    /// Resolves scoped access for `path`/`bookmark`, executes `operation`, and always stops access in `defer`.
    static func withScopedAccess<T>(
        path: String,
        bookmark: Data?,
        operation: (ResolvedAccess) throws -> T
    ) rethrows -> T {
        let access = resolveAndStartAccess(path: path, bookmark: bookmark)
        defer { stopAccess(access) }
        return try operation(access)
    }
}
