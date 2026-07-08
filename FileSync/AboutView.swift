//
//  AboutView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI

struct ComponentLicense: Identifiable {
    let id = UUID()
    let name: String
    let licenseName: String
    let licenseText: String
}

struct AboutView: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    @AppStorage("AppAppearance") private var appAppearance: String = "system"
    
    private var preferredColorScheme: ColorScheme? {
        switch appAppearance {
        case "light":
            return .light
        case "dark":
            return .dark
        default:
            return nil
        }
    }
    @State private var selectedTab = 0 // 0: This App, 1: Components
    
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1"
    }
    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
    @State private var isHoveringTab0 = false
    @State private var isHoveringTab1 = false
    
    // Components state
    @State private var selectedComponentId: UUID = componentsData[0].id
    @State private var hoveringComponentId: UUID? = nil
    
    private let jetBrainsGradient = LinearGradient(
        colors: [
            Color(red: 0.95, green: 0.20, blue: 0.45),
            Color(red: 0.70, green: 0.15, blue: 0.85),
            Color(red: 0.15, green: 0.65, blue: 0.95)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    private static let componentsData = [
        ComponentLicense(
            name: "rsync v3.4.4",
            licenseName: "GPL-3.0",
            licenseText: """
            GNU GENERAL PUBLIC LICENSE
            Version 3, 29 June 2007

            Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>

            Everyone is permitted to copy and distribute verbatim copies of this license document, but changing it is not allowed.

            Preamble
            The GNU General Public License is a free, copyleft license for software and other kinds of works.

            The licenses for most software and other practical works are designed to take away your freedom to share and change the works. By contrast, the GNU General Public License is intended to guarantee your freedom to share and change all versions of a program--to make sure it remains free software for all its users.
            """
        ),
        ComponentLicense(
            name: "Swift",
            licenseName: "Apache-2.0",
            licenseText: """
            Apache License
            Version 2.0, January 2004
            http://www.apache.org/licenses/

            TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

            1. Definitions.
            "License" shall mean the terms and conditions for use, reproduction, and distribution as defined by Sections 1 through 9 of this document.
            "Licensor" shall mean the copyright owner or entity authorized by the copyright owner that is granting the License.
            """
        )
    ]
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                Image("AppLogo2x")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 56, height: 56)
                
                Text("FileSync")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.primary)
                
                Text("\(L10n.version) \(appVersion) (Build \(appBuild))")
                    .font(.system(size: 11))
                    .foregroundColor(.primary.opacity(0.5))
            }
            .padding(.top, 24)
            .padding(.bottom, 16)
            
            // Custom Tab/Segmented Selector (match style)
            HStack(spacing: 24) {
                Button(action: { selectedTab = 0 }) {
                    VStack(spacing: 4) {
                        Text(L10n.tabAboutApp)
                            .font(.system(size: 13, weight: selectedTab == 0 ? .bold : .medium))
                            .foregroundColor(selectedTab == 0 ? .primary : (isHoveringTab0 ? .primary.opacity(0.9) : .primary.opacity(0.6)))
                        
                        if selectedTab == 0 {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color(red: 0.95, green: 0.20, blue: 0.45))
                                .frame(height: 2)
                        } else {
                            Color.clear.frame(height: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringTab0 = hovering
                }
                .animation(.easeInOut(duration: 0.15), value: isHoveringTab0)
                
                Button(action: { selectedTab = 1 }) {
                    VStack(spacing: 4) {
                        Text(L10n.tabAboutComponents)
                            .font(.system(size: 13, weight: selectedTab == 1 ? .bold : .medium))
                            .foregroundColor(selectedTab == 1 ? .primary : (isHoveringTab1 ? .primary.opacity(0.9) : .primary.opacity(0.6)))
                        
                        if selectedTab == 1 {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Color(red: 0.95, green: 0.20, blue: 0.45))
                                .frame(height: 2)
                        } else {
                            Color.clear.frame(height: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringTab1 = hovering
                }
                .animation(.easeInOut(duration: 0.15), value: isHoveringTab1)
            }
            .padding(.bottom, 12)
            
            // Content Area
            VStack(spacing: 0) {
                if selectedTab == 0 {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "link")
                                        .font(.system(size: 11))
                                        .foregroundColor(.primary.opacity(0.5))
                                    Link("GitHub: edward-hsu-1994/FileSync", destination: URL(string: "https://github.com/edward-hsu-1994/FileSync")!)
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(red: 0.15, green: 0.65, blue: 0.95))
                                }
                                
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 11))
                                        .foregroundColor(.primary.opacity(0.5))
                                    Link(L10n.privacyPolicy, destination: URL(string: "https://raw.githubusercontent.com/edward-hsu-1994/FileSync/refs/heads/main/PRIVACY.md")!)
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(red: 0.15, green: 0.65, blue: 0.95))
                                }
                            }
                            .padding(.bottom, 4)
                            
                            Divider()
                                .background(Color.primary.opacity(0.08))
                                .padding(.bottom, 4)
                                
                            Text("MIT License\n\nCopyright (c) 2026 Edward Hsu\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:\n\nThe above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.\n\nTHE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.primary.opacity(0.7))
                                .lineSpacing(3)
                        }
                        .padding(12)
                    }
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                } else {
                    // Two-column master-detail layout for Components, as requested in wireframe
                    HStack(spacing: 0) {
                        // Left column: list of components
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(AboutView.componentsData) { comp in
                                    let isSelected = selectedComponentId == comp.id
                                    let isHovered = hoveringComponentId == comp.id
                                    
                                    Button(action: {
                                        selectedComponentId = comp.id
                                    }) {
                                        Text(comp.name)
                                            .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                            .foregroundColor(isSelected ? .primary : (isHovered ? .primary.opacity(0.9) : .primary.opacity(0.5)))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .fill(isSelected ? Color.primary.opacity(0.08) : (isHovered ? Color.primary.opacity(0.03) : Color.clear))
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .onHover { hovering in
                                        if hovering {
                                            hoveringComponentId = comp.id
                                        } else if hoveringComponentId == comp.id {
                                            hoveringComponentId = nil
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)
                        }
                        .frame(width: 120)
                        
                        // Vertical Separator (Annotated in red in wireframe)
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 1)
                            .padding(.vertical, 8)
                        
                        // Right column: license text of selected component
                        if let selectedComp = AboutView.componentsData.first(where: { $0.id == selectedComponentId }) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 6) {
                                        Text(selectedComp.name)
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(.primary)
                                        Text("(\(selectedComp.licenseName))")
                                            .font(.system(size: 10))
                                            .foregroundColor(.primary.opacity(0.5))
                                    }
                                    .padding(.bottom, 4)
                                    
                                    Text(selectedComp.licenseText)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.primary.opacity(0.7))
                                        .lineSpacing(3)
                                }
                                .padding(12)
                            }
                        } else {
                            Spacer()
                        }
                    }
                    .background(Color.primary.opacity(0.04))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                }
            }
            .frame(height: 180)
            .padding(.horizontal, 24)
            
            Spacer()
            
            // Footer
            Text("Copyright © 2026 Edward Hsu. All rights reserved.")
                .font(.system(size: 10))
                .foregroundColor(.primary.opacity(0.3))
                .padding(.bottom, 16)
        }
        .frame(width: 440, height: 400)
        .background(VisualEffectView().ignoresSafeArea())
        .preferredColorScheme(preferredColorScheme)
    }
}

struct VisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = .underWindowBackground
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

class AboutWindowController {
    static let shared = AboutWindowController()
    private var window: NSWindow?
    
    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        let aboutView = AboutView()
        let hostingController = NSHostingController(rootView: aboutView)
        
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 400),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.title = ""
        newWindow.titlebarAppearsTransparent = true
        newWindow.titleVisibility = .hidden
        newWindow.contentViewController = hostingController
        newWindow.isReleasedWhenClosed = false
        newWindow.level = .statusBar
        
        // Position exactly in the screen center
        let windowWidth: CGFloat = 440
        let windowHeight: CGFloat = 400
        let screen = NSScreen.main ?? NSScreen.screens.first
        if let screenFrame = screen?.frame {
            let x = screenFrame.origin.x + (screenFrame.width - windowWidth) / 2
            let y = screenFrame.origin.y + (screenFrame.height - windowHeight) / 2
            newWindow.setFrame(NSRect(x: x, y: y, width: windowWidth, height: windowHeight), display: true)
        } else {
            newWindow.center()
        }
        
        // Track close to nil it out
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: newWindow,
            queue: .main
        ) { [weak self] _ in
            self?.window = nil
        }
        
        self.window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
