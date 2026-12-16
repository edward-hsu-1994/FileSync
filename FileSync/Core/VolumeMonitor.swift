//
//  VolumeMonitor.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import Foundation
import AppKit
import Observation

/// Represents a detected mounted storage volume.
nonisolated struct VolumeInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String
    let isExternal: Bool

    init(name: String, path: String, isExternal: Bool) {
        self.id = path
        self.name = name
        self.path = path
        self.isExternal = isExternal
    }
}

/// Represents a workspace volume mount or unmount notification event.
nonisolated enum VolumeChangeEvent: Sendable {
    case mounted(URL?)
    case unmounted(URL?)
}

/// Monitors mounted external volumes and workspace mount/unmount notifications.
@MainActor
@Observable
final class VolumeMonitor {
    private(set) var volumes: [VolumeInfo] = []
    var onVolumeEvent: ((VolumeChangeEvent) -> Void)?

    private var observerTokens: [any NSObjectProtocol] = []

    init(startObserving: Bool = true) {
        refresh()

        guard startObserving else { return }

        let center = NSWorkspace.shared.notificationCenter
        let mountToken = center.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                self.onVolumeEvent?(.mounted(volumeURL))
            }
        }

        let unmountToken = center.addObserver(
            forName: NSWorkspace.didUnmountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                self.onVolumeEvent?(.unmounted(volumeURL))
            }
        }

        observerTokens = [mountToken, unmountToken]
    }

    isolated deinit {
        let center = NSWorkspace.shared.notificationCenter
        for token in observerTokens {
            center.removeObserver(token)
        }
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        for token in observerTokens {
            center.removeObserver(token)
        }
        observerTokens.removeAll()
        onVolumeEvent = nil
    }

    internal func simulateVolumeEvent(_ event: VolumeChangeEvent) {
        onVolumeEvent?(event)
    }

    func refresh() {
        volumes = Self.fetchExternalVolumes()
    }

    nonisolated static func fetchExternalVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        let fileManager = FileManager.default
        guard let urls = fileManager.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        var list: [VolumeInfo] = []
        for url in urls {
            let path = url.path
            let resourceValues = try? url.resourceValues(forKeys: Set(keys))
            let name = resourceValues?.volumeName ?? url.lastPathComponent
            let isRemovable = resourceValues?.volumeIsRemovable ?? false
            let isEjectable = resourceValues?.volumeIsEjectable ?? false

            if path != "/" && (isRemovable || isEjectable || path.hasPrefix("/Volumes/")) {
                list.append(VolumeInfo(name: name, path: path, isExternal: true))
            }
        }
        return list
    }
}
