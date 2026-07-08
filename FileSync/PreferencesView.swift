//
//  PreferencesView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import SwiftUI

struct PreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared
    @StateObject private var launchAtLoginManager = LaunchAtLoginManager.shared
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

    var body: some View {
        VStack(spacing: 16) {
            Text(L10n.preferences)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.primary)

            VStack(alignment: .leading, spacing: 12) {
                // Language Settings
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.language)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    Picker("", selection: $languageManager.selectedLanguage) {
                        Text(L10n.systemDefault).tag("system")
                        Text(L10n.english).tag("en")
                        Text(L10n.traditionalChinese).tag("zh-Hant")
                        Text(L10n.simplifiedChinese).tag("zh-Hans")
                        Text(L10n.japanese).tag("ja")
                    }
                    .labelsHidden()
                    .buttonSizing(.flexible)
                    .pickerStyle(.menu)
                }

                // Appearance Settings
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.appearance)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary.opacity(0.6))

                    Picker("", selection: $appAppearance) {
                        Text(L10n.themeSystem).tag("system")
                        Text(L10n.themeLight).tag("light")
                        Text(L10n.themeDark).tag("dark")
                    }
                    .labelsHidden()
                    .buttonSizing(.flexible)
                    .pickerStyle(.menu)
                    .onChange(of: appAppearance) { _, newValue in
                        ThemeManager.applyAppearance(newValue)
                    }
                }

                Toggle(L10n.launchAtLogin, isOn: $launchAtLoginManager.isEnabled)
                    .toggleStyle(.checkbox)
                    .foregroundColor(.primary)
            }
            .padding(.horizontal, 16)

            Spacer()

            HStack {
                Spacer()
                Button(L10n.save) {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
        .frame(width: 320, height: 240)
        .background(VisualEffectView())
        .preferredColorScheme(preferredColorScheme)
    }
}
