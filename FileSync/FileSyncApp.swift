//
//  FileSyncApp.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import SwiftUI
import SwiftData
import Cocoa

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarManager: StatusBarManager?
    private(set) var modelContainer: ModelContainer?
    private(set) var syncCoordinator: SyncCoordinator?
    private(set) var volumeMonitor: VolumeMonitor?
    let appUIState = AppUIState()

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            SyncTaskDataModel.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, configurations: [modelConfiguration])
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.isRunningTests {
            return
        }

        // Enforce single instance constraint
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let otherInstances = runningApps.filter { $0.processIdentifier != currentPID }

        if !otherInstances.isEmpty {
            otherInstances.first?.activate()
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.isRunningTests {
            return
        }

        let container: ModelContainer
        do {
            container = try Self.makeModelContainer(inMemory: false)
        } catch {
            print("Could not create ModelContainer: \(error)")
            NSApp.activate(ignoringOtherApps: true)

            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = L10n.errorDatabaseInitTitle
            alert.informativeText = L10n.errorDatabaseInitMessage(error.localizedDescription)
            alert.addButton(withTitle: L10n.quitApp)
            alert.addButton(withTitle: L10n.continueInMemory)

            let response = alert.runModal()
            if response == .alertSecondButtonReturn {
                do {
                    container = try Self.makeModelContainer(inMemory: true)
                } catch {
                    print("Could not create in-memory ModelContainer: \(error)")
                    NSApp.terminate(nil)
                    return
                }
            } else {
                NSApp.terminate(nil)
                return
            }
        }

        self.modelContainer = container

        let coordinator = SyncCoordinator(modelContainer: container)
        coordinator.reconcileOnLaunch()
        self.syncCoordinator = coordinator

        let monitor = VolumeMonitor()
        self.volumeMonitor = monitor

        statusBarManager = StatusBarManager(
            modelContainer: container,
            syncCoordinator: coordinator,
            volumeMonitor: monitor,
            appUIState: appUIState
        )

        BackgroundSyncManager.shared.start(
            modelContainer: container,
            syncCoordinator: coordinator,
            volumeMonitor: monitor
        )

        // Apply saved theme appearance
        let savedAppearance = UserDefaults.standard.string(forKey: "AppAppearance") ?? "system"
        ThemeManager.applyAppearance(savedAppearance)
    }

    func applicationWillTerminate(_ notification: Notification) {
        BackgroundSyncManager.shared.stop()
        volumeMonitor?.stop()
    }
}

@main
struct FileSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class ThemeManager {
    static func applyAppearance(_ appearanceString: String) {
        let appearanceName: NSAppearance.Name?
        switch appearanceString {
        case "light":
            appearanceName = .aqua
        case "dark":
            appearanceName = .darkAqua
        default:
            appearanceName = nil // Follow system
        }

        let appearance = appearanceName.flatMap { NSAppearance(named: $0) }

        Task { @MainActor in
            NSApp.appearance = appearance
            for window in NSApp.windows {
                window.appearance = appearance
            }
        }
    }
}
