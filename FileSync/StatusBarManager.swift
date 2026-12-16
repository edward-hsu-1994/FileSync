//
//  StatusBarManager.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import Cocoa
import SwiftUI
import SwiftData
import Observation

/// Observable UI state shared between `StatusBarManager` and the popover root views.
@MainActor
@Observable
final class AppUIState {
    var showingPreferences = false
    var isPresentingSheet = false
    var dismissToken = UUID()

    func dismissSheets() {
        showingPreferences = false
        isPresentingSheet = false
        dismissToken = UUID()
    }
}

@MainActor
final class StatusBarManager: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var lastClosedTimestamp: TimeInterval = 0

    private let syncCoordinator: SyncCoordinator
    private let appUIState: AppUIState
    private var resignActiveObserver: (any NSObjectProtocol)?

    init(
        modelContainer: ModelContainer,
        syncCoordinator: SyncCoordinator,
        volumeMonitor: VolumeMonitor,
        appUIState: AppUIState
    ) {
        self.syncCoordinator = syncCoordinator
        self.appUIState = appUIState
        super.init()

        // Initialize popover
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 420, height: 500)
        popover.behavior = .transient

        let contentView = ContentView()
            .modelContainer(modelContainer)
            .environment(syncCoordinator)
            .environment(volumeMonitor)
            .environment(appUIState)

        popover.contentViewController = NSHostingController(rootView: contentView)
        self.popover = popover
        popover.delegate = self

        // Initialize Status Bar Item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let image = NSImage(named: "StatusBarIcon") {
                image.isTemplate = true
                button.image = image
            } else {
                button.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "FileSync")
            }
            button.action = #selector(statusBarButtonClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        // Close popover when application loses focus (unless editing a modal sheet)
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applicationDidResignActive()
            }
        }

        observeSyncState()
        observeSheetState()
    }

    isolated deinit {
        if let resignActiveObserver {
            NotificationCenter.default.removeObserver(resignActiveObserver)
        }
    }

    private func observeSyncState() {
        updateStatusButtonAppearance()
        withObservationTracking {
            _ = syncCoordinator.syncingCount
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeSyncState()
            }
        }
    }

    private func observeSheetState() {
        popover.behavior = appUIState.isPresentingSheet ? .applicationDefined : .transient
        withObservationTracking {
            _ = appUIState.isPresentingSheet
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeSheetState()
            }
        }
    }

    private func updateStatusButtonAppearance() {
        guard let button = statusItem.button else { return }
        let syncingCount = syncCoordinator.syncingCount
        if syncingCount > 0 {
            button.toolTip = String(format: L10n.statusMessageSyncing, syncingCount)
            button.contentTintColor = .systemBlue
        } else {
            button.toolTip = L10n.appName
            button.contentTintColor = nil
        }
    }

    func applicationDidResignActive() {
        guard !appUIState.isPresentingSheet else { return }
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    // MARK: - NSPopoverDelegate

    func popoverWillClose(_ notification: Notification) {
        lastClosedTimestamp = Date().timeIntervalSince1970
        appUIState.dismissSheets()
    }

    func showPopover() {
        if let button = statusItem.button, !popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        }
    }

    @objc func runAllSyncsClicked() {
        syncCoordinator.runAllSyncs()
    }

    @objc func pauseAllSyncsClicked() {
        syncCoordinator.pauseAllSyncs()
    }

    @objc func preferencesClicked() {
        showPopover()
        appUIState.showingPreferences = true
    }

    @objc func aboutClicked() {
        AboutWindowController.shared.show()
    }

    @objc func quitClicked() {
        NSApplication.shared.terminate(nil)
    }

    @objc func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            // Right-click context menu
            let menu = NSMenu()

            let runAllItem = NSMenuItem(title: L10n.runAllSyncs, action: #selector(runAllSyncsClicked), keyEquivalent: "")
            runAllItem.target = self
            menu.addItem(runAllItem)

            let pauseAllItem = NSMenuItem(title: L10n.pauseAllSyncs, action: #selector(pauseAllSyncsClicked), keyEquivalent: "")
            pauseAllItem.target = self
            menu.addItem(pauseAllItem)

            menu.addItem(NSMenuItem.separator())

            let prefItem = NSMenuItem(title: L10n.preferences, action: #selector(preferencesClicked), keyEquivalent: ",")
            prefItem.target = self
            menu.addItem(prefItem)

            menu.addItem(NSMenuItem.separator())

            let aboutItem = NSMenuItem(title: L10n.aboutFileSync, action: #selector(aboutClicked), keyEquivalent: "")
            aboutItem.target = self
            menu.addItem(aboutItem)

            let quitItem = NSMenuItem(title: L10n.quitFileSync, action: #selector(quitClicked), keyEquivalent: "q")
            quitItem.target = self
            menu.addItem(quitItem)

            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        } else {
            // Left-click displays the main floating popover view
            let now = Date().timeIntervalSince1970
            if now - lastClosedTimestamp < 0.25 {
                return
            }

            if popover.isShown {
                popover.performClose(sender)
            } else {
                NSApp.activate(ignoringOtherApps: true)
                popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
                popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
            }
        }
    }
}
