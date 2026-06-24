//
//  StatusBarManager.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import Cocoa
import SwiftUI
import SwiftData

class StatusBarManager: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var lastClosedTimestamp: TimeInterval = 0
    
    init(modelContainer: ModelContainer) {
        super.init()
        
        // Initialize popover
        let popover = NSPopover()
        popover.contentSize = NSSize(width: 420, height: 500)
        popover.behavior = .transient // Automatically closes when clicking outside
        
        let contentView = ContentView()
            .modelContainer(modelContainer)
        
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
            
            // Allow button to respond to both left and right mouse click events
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        
        // Add observer for when application loses focus
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc func applicationDidResignActive() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }
    
    // MARK: - NSPopoverDelegate
    
    func popoverWillClose(_ notification: Notification) {
        lastClosedTimestamp = Date().timeIntervalSince1970
        NotificationCenter.default.post(name: Notification.Name("PopoverWillCloseNotification"), object: nil)
    }
    
    func showPopover() {
        if let button = statusItem.button, !popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        }
    }
    
    @objc func runAllSyncsClicked() {
        NotificationCenter.default.post(name: Notification.Name("RunAllSyncsNotification"), object: nil)
    }
    
    @objc func pauseAllSyncsClicked() {
        NotificationCenter.default.post(name: Notification.Name("PauseAllSyncsNotification"), object: nil)
    }
    
    @objc func preferencesClicked() {
        showPopover()
        NotificationCenter.default.post(name: Notification.Name("ShowPreferencesNotification"), object: nil)
    }
    
    @objc func checkForUpdatesClicked() {
        NotificationCenter.default.post(name: Notification.Name("CheckForUpdatesNotification"), object: nil)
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
            
            // let updateItem = NSMenuItem(title: L10n.checkForUpdates, action: #selector(checkForUpdatesClicked), keyEquivalent: "")
            // updateItem.target = self
            // menu.addItem(updateItem)
            
            menu.addItem(NSMenuItem.separator())
            
            let aboutItem = NSMenuItem(title: L10n.aboutFileSync, action: #selector(aboutClicked), keyEquivalent: "")
            aboutItem.target = self
            menu.addItem(aboutItem)
            
            let quitItem = NSMenuItem(title: L10n.quitFileSync, action: #selector(quitClicked), keyEquivalent: "q")
            quitItem.target = self
            menu.addItem(quitItem)
            
            // Display context menu aligned directly below the status item button
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        } else {
            // Left-click displays the main floating popover view
            let now = Date().timeIntervalSince1970
            if now - lastClosedTimestamp < 0.25 {
                // The popover was just closed via a transient (mouse-down) click on the status item itself.
                // Do not immediately reopen it.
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
