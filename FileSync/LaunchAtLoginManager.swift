//
//  LaunchAtLoginManager.swift
//  FileSync
//
//  Created by Antigravity on 2026/6/24.
//

import Foundation
import ServiceManagement
import Combine

class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()
    
    @Published var isEnabled: Bool = false {
        didSet {
            let currentStatus = SMAppService.mainApp.status
            let targetStatus = isEnabled
            
            if targetStatus && currentStatus != .enabled {
                do {
                    try SMAppService.mainApp.register()
                    print("Successfully registered launch at login")
                } catch {
                    print("Failed to register launch at login: \(error)")
                    // Revert state if registration failed
                    DispatchQueue.main.async {
                        self.isEnabled = SMAppService.mainApp.status == .enabled
                    }
                }
            } else if !targetStatus && currentStatus == .enabled {
                do {
                    try SMAppService.mainApp.unregister()
                    print("Successfully unregistered launch at login")
                } catch {
                    print("Failed to unregister launch at login: \(error)")
                    // Revert state if unregistration failed
                    DispatchQueue.main.async {
                        self.isEnabled = SMAppService.mainApp.status == .enabled
                    }
                }
            }
        }
    }
    
    private init() {
        self.isEnabled = SMAppService.mainApp.status == .enabled
    }
    
    func refreshStatus() {
        self.isEnabled = SMAppService.mainApp.status == .enabled
    }
}
