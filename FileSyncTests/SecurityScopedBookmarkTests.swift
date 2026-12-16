//
//  SecurityScopedBookmarkTests.swift
//  FileSyncTests
//

import Foundation
import SwiftData
import Testing
@testable import FileSync

@MainActor
struct SecurityScopedBookmarkTests {
    @Test
    func resolvesFallbackURLWhenBookmarkIsNilOrInvalid() {
        let targetPath = "/tmp/filesync-fallback-test"

        let nilBookmarkAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess(path: targetPath, bookmark: nil)
        #expect(nilBookmarkAccess.url == URL(fileURLWithPath: targetPath))
        #expect(nilBookmarkAccess.isSecurityScoped == false)
        #expect(nilBookmarkAccess.refreshedBookmark == nil)
        #expect(nilBookmarkAccess.didResolveFromBookmark == false)
        SecurityScopedBookmarkResolver.stopAccess(nilBookmarkAccess)

        let corruptBookmarkAccess = SecurityScopedBookmarkResolver.resolveAndStartAccess(
            path: targetPath,
            bookmark: Data([0xDE, 0xAD, 0xBE, 0xEF])
        )
        #expect(corruptBookmarkAccess.url == URL(fileURLWithPath: targetPath))
        #expect(corruptBookmarkAccess.isSecurityScoped == false)
        #expect(corruptBookmarkAccess.refreshedBookmark == nil)
        #expect(corruptBookmarkAccess.didResolveFromBookmark == false)

        let returnedPath = SecurityScopedBookmarkResolver.withScopedAccess(path: targetPath, bookmark: nil) { access in
            access.url.path
        }
        #expect(returnedPath == targetPath)
    }

    @Test
    func clearsBookmarkOnlyWhenManualPathEditChangesBookmarkedPath() {
        let bookmark = Data([0x01, 0x02, 0x03, 0x04])
        let bookmarkedPath = "/Users/example/Documents"

        // Unchanged path preserves bookmark
        let kept = TaskValidation.resolvedBookmarkAfterPathEdit(
            newPath: bookmarkedPath,
            bookmarkedPath: bookmarkedPath,
            currentBookmark: bookmark
        )
        #expect(kept == bookmark)

        // Manual edit away from bookmarked path clears bookmark
        let cleared = TaskValidation.resolvedBookmarkAfterPathEdit(
            newPath: "/Users/example/Desktop",
            bookmarkedPath: bookmarkedPath,
            currentBookmark: bookmark
        )
        #expect(cleared == nil)

        // Nil currentBookmark stays nil regardless of path
        let staysNil = TaskValidation.resolvedBookmarkAfterPathEdit(
            newPath: bookmarkedPath,
            bookmarkedPath: bookmarkedPath,
            currentBookmark: nil
        )
        #expect(staysNil == nil)
    }

    @Test
    func appDelegateCreatesInMemoryModelContainerCleanly() throws {
        let container = try AppDelegate.makeModelContainer(inMemory: true)
        let task = SyncTaskDataModel(
            id: UUID(),
            name: "Container Smoke",
            sourcePath: "/tmp/a",
            sourceBookmark: nil,
            destinationPath: "/tmp/b",
            destinationBookmark: nil,
            isEnabled: true,
            triggerType: .manual,
            triggerDevicePath: nil,
            triggerInterval: nil,
            isIncremental: true
        )
        container.mainContext.insert(task)
        try container.mainContext.save()

        let fetched = try container.mainContext.fetch(FetchDescriptor<SyncTaskDataModel>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.id == task.id)
    }
}
