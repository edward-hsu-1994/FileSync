//
//  SyncTaskPath.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation

/// Wraps a directory path and its security-scoped bookmark data for Sandboxed file access.
nonisolated struct SyncTaskPath: Codable, Sendable, Equatable {
    /// The absolute path to the directory.
    var path: String
    /// The security-scoped bookmark data used to persist sandbox access permission.
    var bookmark: Data?

    /// Initializes a new task path.
    /// - Parameters:
    ///   - path: The absolute path of the directory.
    ///   - bookmark: Optional security-scoped bookmark data.
    init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }
}
