//
//  HistoryListView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI
import AppKit

/// Displays flattened synchronization run history across all tasks,
/// decoding `runsData` only when task identifiers, names, or `runsData` payloads change.
struct HistoryListView: View {
    private struct TaskHistoryFingerprint: Equatable {
        let id: UUID
        let name: String
        let runsData: Data
    }

    let tasks: [SyncTaskDataModel]
    var searchText: String = ""

    @State private var historyItems: [HistoryItem] = []

    private var historyDataFingerprint: [TaskHistoryFingerprint] {
        tasks.map { TaskHistoryFingerprint(id: $0.id, name: $0.name, runsData: $0.runsData) }
    }

    private var filteredHistoryItems: [HistoryItem] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return historyItems }
        return historyItems.filter { item in
            item.taskName.localizedCaseInsensitiveContains(trimmed) ||
            (item.message?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    var body: some View {
        Group {
            if filteredHistoryItems.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "clock")
                        .font(.system(size: 40))
                        .foregroundColor(.primary.opacity(0.2))
                    Text(historyItems.isEmpty ? L10n.noHistory : L10n.noMatchingHistory)
                        .font(.system(size: 13))
                        .foregroundColor(.primary.opacity(0.4))
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        Text(L10n.recentHistory)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.primary.opacity(0.4))
                            .padding(.horizontal, 4)

                        ForEach(filteredHistoryItems) { item in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(SyncPresentationHelpers.statusColor(for: item.status))
                                    .frame(width: 8, height: 8)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.taskName)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)

                                    Text(item.message ?? SyncPresentationHelpers.statusLabelText(for: item.status))
                                        .font(.system(size: 10))
                                        .foregroundColor(SyncPresentationHelpers.statusColor(for: item.status))
                                        .lineLimit(3)
                                }

                                Spacer()

                                HStack(spacing: 8) {
                                    Text(SyncPresentationHelpers.formatHistoryDisplayDate(item.time))
                                        .font(.system(size: 10))
                                        .foregroundColor(.primary.opacity(0.4))
                                        .help(SyncPresentationHelpers.formatHistoryTooltipDate(item.time))

                                    CopyHistoryRowButton {
                                        copyToClipboard(item)
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.02))
                            .cornerRadius(6)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .onChange(of: historyDataFingerprint, initial: true) { _, _ in
            rebuildHistoryItems()
        }
    }

    private func rebuildHistoryItems() {
        historyItems = tasks.flatMap { dataModel in
            dataModel.decodedRuns().map { run in
                HistoryItem(
                    id: run.id,
                    taskName: dataModel.name,
                    status: run.status,
                    message: run.message,
                    time: run.endTime ?? run.startTime
                )
            }
        }
        .sorted { $0.time > $1.time }
    }

    private func copyToClipboard(_ item: HistoryItem) {
        let copyText = SyncPresentationHelpers.formatHistoryCopyText(item)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copyText, forType: .string)
    }
}

private struct CopyHistoryRowButton: View {
    let action: () -> Void

    @State private var justCopied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HoverIconButton(
            systemImage: justCopied ? "checkmark" : "doc.on.doc",
            iconFontSize: 9,
            buttonSize: 18,
            baseColor: justCopied ? .green : .primary.opacity(0.4),
            hoverColor: justCopied ? .green : .primary,
            baseBackgroundColor: .primary.opacity(0.04),
            hoverBackgroundColor: .primary.opacity(0.12),
            baseBorderColor: .primary.opacity(0.08),
            hoverBorderColor: .primary.opacity(0.2),
            tooltip: justCopied ? L10n.copied : L10n.copyHistoryHelp
        ) {
            action()
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                justCopied = true
            }
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    justCopied = false
                }
            }
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }
}
