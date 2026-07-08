//
//  FileSyncApp.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import SwiftUI
import SwiftData
import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarManager: StatusBarManager?
    
    lazy var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            SyncTaskDataModel.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()
    
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Enforce single instance constraint
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let otherInstances = runningApps.filter { $0.processIdentifier != currentPID }
        
        if !otherInstances.isEmpty {
            // Activate the existing running instance
            otherInstances.first?.activate()
            // Terminate this new instance immediately before initializing window/data model
            NSApplication.shared.terminate(nil)
        }
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBarManager = StatusBarManager(modelContainer: sharedModelContainer)
        BackgroundSyncManager.shared.start(modelContainer: sharedModelContainer)
        
        // Apply saved theme appearance
        let savedAppearance = UserDefaults.standard.string(forKey: "AppAppearance") ?? "system"
        ThemeManager.applyAppearance(savedAppearance)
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

class ThemeManager {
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
        
        let appearance = appearanceName != nil ? NSAppearance(named: appearanceName!) : nil
        
        DispatchQueue.main.async {
            NSApp.appearance = appearance
            for window in NSApp.windows {
                window.appearance = appearance
            }
        }
    }
}
