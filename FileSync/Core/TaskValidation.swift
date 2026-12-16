//
//  TaskValidation.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Pure validation helpers for task names, volume containment, directory accessibility, and bookmark editing.
nonisolated enum TaskValidation: Sendable {
    /// Trims leading and trailing whitespace and newlines from a task name.
    static func trimmedTaskName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Checks whether `path` is equal to `volumePath` or strictly inside `volumePath` as a subdirectory.
    /// Prevents prefix collisions such as `/Volumes/USB` matching `/Volumes/USB2`.
    static func isPath(_ path: String, insideVolume volumePath: String) -> Bool {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !volumePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        let normalizedVolume = URL(fileURLWithPath: volumePath).standardizedFileURL.path

        if normalizedPath == normalizedVolume {
            return true
        }
        if normalizedVolume == "/" {
            return normalizedPath.hasPrefix("/")
        }
        return normalizedPath.hasPrefix(normalizedVolume + "/")
    }

    /// Validates that `triggerDevicePath` is non-empty and that at least one of `sourcePath` or `destinationPath`
    /// resides inside `triggerDevicePath`.
    static func isDevicePathValid(triggerDevicePath: String, sourcePath: String, destinationPath: String) -> Bool {
        guard !triggerDevicePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        let isSourceOnDevice = isPath(sourcePath, insideVolume: triggerDevicePath)
        let isDestinationOnDevice = isPath(destinationPath, insideVolume: triggerDevicePath)
        return isSourceOnDevice || isDestinationOnDevice
    }

    /// Returns `true` when either path is empty or their standardized paths differ.
    static func isPathDifferent(sourcePath: String, destinationPath: String) -> Bool {
        let trimmedSource = sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDestination = destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSource.isEmpty, !trimmedDestination.isEmpty else {
            return true
        }

        let normalizedSource = URL(fileURLWithPath: sourcePath).standardizedFileURL.path
        let normalizedDestination = URL(fileURLWithPath: destinationPath).standardizedFileURL.path
        return normalizedSource != normalizedDestination
    }

    /// Resolves any security-scoped bookmark and checks whether the resolved path exists and is a directory.
    static func isDirectoryAccessible(path: String, bookmark: Data?) -> Bool {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty || bookmark != nil else {
            return false
        }

        return SecurityScopedBookmarkResolver.withScopedAccess(path: path, bookmark: bookmark) { access in
            if trimmedPath.isEmpty && !access.didResolveFromBookmark {
                return false
            }
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: access.url.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
    }

    /// Clears `currentBookmark` when the user manually edits the path away from `bookmarkedPath`.
    static func resolvedBookmarkAfterPathEdit(
        newPath: String,
        bookmarkedPath: String?,
        currentBookmark: Data?
    ) -> Data? {
        guard let currentBookmark else { return nil }
        if newPath != bookmarkedPath {
            return nil
        }
        return currentBookmark
    }
}
