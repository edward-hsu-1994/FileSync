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

    var body: some View {
        VStack(spacing: 16) {
            Text(L10n.preferences)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.language)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.6))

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

                Toggle(L10n.launchAtLogin, isOn: $launchAtLoginManager.isEnabled)
                    .toggleStyle(.checkbox)
                    .foregroundColor(.white)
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
        .frame(width: 320, height: 200)
        .background(Color(red: 0.12, green: 0.10, blue: 0.15))
        .preferredColorScheme(.dark)
    }
}
