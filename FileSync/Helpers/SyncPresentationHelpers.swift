//
//  SyncPresentationHelpers.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI
import AppKit
import Foundation

/// Lightweight value model representing a single entry in the synchronization history list.
nonisolated struct HistoryItem: Identifiable, Sendable, Equatable {
    let id: UUID
    let taskName: String
    let status: SyncRunStatus
    let message: String?
    let time: Date
}

/// Shared visual theme constants for FileSync views.
enum AppTheme {
    static let jetBrainsGradient = LinearGradient(
        colors: [
            Color(red: 0.95, green: 0.20, blue: 0.45), // Pink
            Color(red: 0.70, green: 0.15, blue: 0.85), // Purple
            Color(red: 0.15, green: 0.65, blue: 0.95)  // Blue
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Applies the user-selected appearance preference (`system`, `light`, `dark`) to any SwiftUI view.
struct AppAppearanceModifier: ViewModifier {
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

    func body(content: Content) -> some View {
        content.preferredColorScheme(preferredColorScheme)
    }
}

extension View {
    /// Applies the persisted FileSync appearance preference (`AppAppearance`) as a preferred color scheme.
    func applyAppAppearance() -> some View {
        modifier(AppAppearanceModifier())
    }
}

/// Shared UI presentation helpers for task statuses, paths, Finder opening, and history clipboard formatting.
enum SyncPresentationHelpers {
    private static let historyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    private static let historyTimeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let historyShortDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    static func statusGradient(for status: SyncRunStatus) -> LinearGradient {
        switch status {
        case .syncing:
            return LinearGradient(colors: [Color.blue, Color.cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .success:
            return LinearGradient(colors: [Color.green, Color(red: 0.1, green: 0.8, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .error:
            return LinearGradient(colors: [Color.red, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .idle:
            return LinearGradient(colors: [Color.gray.opacity(0.6), Color.gray.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .stopped:
            return LinearGradient(colors: [Color.gray.opacity(0.5), Color.gray.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .pending:
            return LinearGradient(colors: [Color.orange.opacity(0.8), Color.yellow.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    static func statusIconName(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return "checkmark"
        case .error:
            return "exclamationmark.triangle"
        case .stopped:
            return "stop.fill"
        case .pending:
            return "hourglass"
        case .idle, .syncing:
            return "folder"
        }
    }

    static func statusColor(for status: SyncRunStatus) -> Color {
        switch status {
        case .success:
            return Color.green.opacity(0.8)
        case .error:
            return Color.red.opacity(0.8)
        case .stopped:
            return Color.gray.opacity(0.8)
        case .pending:
            return Color.orange.opacity(0.8)
        case .idle, .syncing:
            return Color.primary.opacity(0.4)
        }
    }

    static func statusLabelText(for status: SyncRunStatus) -> String {
        switch status {
        case .success:
            return L10n.statusSuccess
        case .error:
            return L10n.statusError
        case .stopped:
            return L10n.statusStopped
        case .pending:
            return L10n.statusPending
        case .syncing:
            return L10n.statusSyncing
        case .idle:
            return L10n.statusIdle
        }
    }

    static func triggerTypeBadgeText(for type: SyncTriggerType) -> String {
        switch type {
        case .device:
            return L10n.triggerDevice
        case .realtime:
            return L10n.triggerRealtime
        case .interval:
            return L10n.triggerSchedule
        case .manual:
            return L10n.triggerManual
        }
    }

    static func shortTriggerBadgeText(for type: SyncTriggerType) -> String {
        switch type {
        case .device:
            return L10n.triggerDeviceShort
        case .realtime, .interval, .manual:
            return triggerTypeBadgeText(for: type)
        }
    }

    static func formatHistoryDisplayDate(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return historyTimeOnlyFormatter.string(from: date)
        }
        return historyShortDateTimeFormatter.string(from: date)
    }

    static func formatHistoryTooltipDate(_ date: Date) -> String {
        historyDateFormatter.string(from: date)
    }

    static func truncatePath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if url.pathComponents.count > 2 {
            let last = url.lastPathComponent
            let prev = url.deletingLastPathComponent().lastPathComponent
            return ".../\(prev)/\(last)"
        }
        return path
    }

    static func openInFinder(path: String, bookmark: Data?) {
        SecurityScopedBookmarkResolver.withScopedAccess(path: path, bookmark: bookmark) { access in
            _ = NSWorkspace.shared.open(access.url)
        }
    }

    static func formatHistoryCopyText(_ item: HistoryItem) -> String {
        let timeStr = historyDateFormatter.string(from: item.time)
        let statusStr = statusLabelText(for: item.status)
        let messageStr = item.message ?? ""

        return """
        [SyncTask History]
        Task Name: \(item.taskName)
        Status: \(statusStr)
        Time: \(timeStr)
        Details: \(messageStr)
        """
    }
}
