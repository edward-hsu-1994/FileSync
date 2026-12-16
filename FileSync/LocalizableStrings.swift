//
//  LocalizableStrings.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/17.
//

import Foundation
import SwiftUI
import Combine

class LanguageManager: ObservableObject {
    static let shared = LanguageManager()

    @AppStorage("AppLanguage") var selectedLanguage: String = "system" {
        didSet {
            Task { @MainActor in
                self.objectWillChange.send()
            }
        }
    }

    nonisolated static func resolveLocalizedString(_ key: String) -> String {
        let lang = UserDefaults.standard.string(forKey: "AppLanguage") ?? "system"
        let bundle: Bundle
        if lang != "system",
           let path = Bundle.main.path(forResource: lang, ofType: "lproj"),
           let customBundle = Bundle(path: path) {
            bundle = customBundle
        } else {
            bundle = Bundle.main
        }
        return NSLocalizedString(key, bundle: bundle, comment: "")
    }

    func localizedString(_ key: String) -> String {
        Self.resolveLocalizedString(key)
    }
}

nonisolated struct L10n: Sendable {
    private static func localized(_ key: String) -> String {
        LanguageManager.resolveLocalizedString(key)
    }

    static var appName: String { localized("app_name") }
    static var syncTasks: String { localized("sync_tasks") }
    static var history: String { localized("history") }
    static var searchPlaceholder: String { localized("search_placeholder") }
    static var searchTasks: String { localized("search_tasks") }
    static var searchHistoryPlaceholder: String { localized("search_history_placeholder") }
    static var noTasks: String { localized("no_tasks") }
    static var noMatchingTasks: String { localized("no_matching_tasks") }
    static var noHistory: String { localized("no_history") }
    static var noMatchingHistory: String { localized("no_matching_history") }
    static var addSyncTask: String { localized("add_sync_task") }
    static var editSyncTask: String { localized("edit_sync_task") }
    static var save: String { localized("save") }
    static var done: String { localized("done") }
    static var cancel: String { localized("cancel") }
    static var taskName: String { localized("task_name") }
    static var taskNamePlaceholder: String { localized("task_name_placeholder") }
    static var sourceFolder: String { localized("source_folder") }
    static var sourceFolderPlaceholder: String { localized("source_folder_placeholder") }
    static var destinationFolder: String { localized("destination_folder") }
    static var destinationFolderPlaceholder: String { localized("destination_folder_placeholder") }
    static var browse: String { localized("browse") }
    static var runAllSyncs: String { localized("run_all_syncs") }
    static var pauseAllSyncs: String { localized("pause_all_syncs") }
    static var preferences: String { localized("preferences") }
    static var aboutFileSync: String { localized("about_file_sync") }
    static var quitFileSync: String { localized("quit_file_sync") }
    static var version: String { localized("version") }
    static var detectedVolumes: String { localized("detected_volumes") }
    static var selectVolumePlaceholder: String { localized("select_volume_placeholder") }
    static var triggerType: String { localized("trigger_type") }
    static var triggerManual: String { localized("trigger_manual") }
    static var triggerDevice: String { localized("trigger_device") }
    static var triggerDeviceShort: String { localized("trigger_device_short") }
    static var triggerRealtime: String { localized("trigger_realtime") }
    static var triggerSchedule: String { localized("trigger_schedule") }
    static var triggerFrequency: String { localized("trigger_frequency") }
    static var triggerDeviceError: String { localized("trigger_device_error") }
    static var minutesFormat: String { localized("minutes_format") }
    static var hoursFormat: String { localized("hours_format") }
    static var incrementalSync: String { localized("incremental_sync") }
    static var nonIncrementalWarning: String { localized("non_incremental_warning") }
    static var settings: String { localized("settings") }
    static var taskEnabled: String { localized("task_enabled") }
    static var pathSameError: String { localized("path_same_error") }

    // Statuses
    static var statusIdle: String { localized("status_idle") }
    static var statusSyncing: String { localized("status_syncing") }
    static var statusSuccess: String { localized("status_success") }
    static var statusError: String { localized("status_error") }
    static var statusPending: String { localized("status_pending") }
    static var statusDisabled: String { localized("status_disabled") }
    static var statusStopped: String { localized("status_stopped") }
    static var statusMessageSyncing: String { localized("status_message_syncing") }
    static var statusMessageErrors: String { localized("status_message_errors") }
    static var statusMessageAllSynced: String { localized("status_message_all_synced") }
    static var preparingSync: String { localized("preparing_sync") }
    static var syncCompleted: String { localized("sync_completed") }
    static var syncCompletedVanishedFiles: String { localized("sync_completed_vanished_files") }
    static var stopSync: String { localized("stop_sync") }
    static var syncNow: String { localized("sync_now") }

    // Execution & Errors
    static func syncingFile(_ file: String) -> String {
        String(format: localized("syncing_file"), file)
    }

    static func errorSourceInvalid(_ path: String) -> String {
        String(format: localized("error_source_invalid"), path)
    }

    static func errorDestinationInvalid(_ path: String) -> String {
        String(format: localized("error_destination_invalid"), path)
    }

    static func errorRsyncNotFound(_ path: String) -> String {
        String(format: localized("error_rsync_not_found"), path)
    }

    static func errorSyncExitCode(_ code: Int32) -> String {
        String(format: localized("error_sync_exit_code"), code)
    }

    static var errorSyncPartialTransfer: String { localized("error_sync_partial_transfer") }

    static func errorLaunchRsync(_ reason: String) -> String {
        String(format: localized("error_launch_rsync"), reason)
    }

    static var errorDatabaseInitTitle: String { localized("error_database_init_title") }

    static func errorDatabaseInitMessage(_ reason: String) -> String {
        String(format: localized("error_database_init_message"), reason)
    }

    static var quitApp: String { localized("quit_app") }
    static var continueInMemory: String { localized("continue_in_memory") }

    // Menu
    static var menuRunSync: String { localized("menu_run_sync") }
    static var menuToggleEnable: String { localized("menu_toggle_enable") }
    static var menuToggleDisable: String { localized("menu_toggle_disable") }
    static var menuOpenSource: String { localized("menu_open_source") }
    static var menuOpenDestination: String { localized("menu_open_destination") }
    static var menuEdit: String { localized("menu_edit") }
    static var menuDelete: String { localized("menu_delete") }
    static var selectFolderTitle: String { localized("select_folder_title") }
    static var recentHistory: String { localized("recent_history") }
    static var agoSuffix: String { localized("ago_suffix") }

    // Language Preferences
    static var language: String { localized("language") }
    static var systemDefault: String { localized("system_default") }
    static var english: String { localized("english") }
    static var traditionalChinese: String { localized("traditional_chinese") }
    static var simplifiedChinese: String { localized("simplified_chinese") }
    static var japanese: String { localized("japanese") }

    // About Panel
    static var tabAboutApp: String { localized("tab_about_app") }
    static var tabAboutComponents: String { localized("tab_about_components") }
    static var copyHistoryHelp: String { localized("copy_history_help") }
    static var copyErrorDetails: String { localized("copy_error_details") }
    static var refreshVolumesTooltip: String { localized("refresh_volumes_tooltip") }
    static var moreOptions: String { localized("more_options") }
    static var launchAtLogin: String { localized("launch_at_login") }
    static var copied: String { localized("copied") }
    static var labelSource: String { localized("label_source") }
    static var labelDestination: String { localized("label_destination") }

    // Theme Preferences
    static var appearance: String { localized("appearance") }
    static var themeSystem: String { localized("theme_system") }
    static var themeLight: String { localized("theme_light") }
    static var themeDark: String { localized("theme_dark") }
    static var privacyPolicy: String { localized("privacy_policy") }
}
