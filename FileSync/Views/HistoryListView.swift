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

    @State private var historyItems: [HistoryItem] = []

    private var historyDataFingerprint: [TaskHistoryFingerprint] {
        tasks.map { TaskHistoryFingerprint(id: $0.id, name: $0.name, runsData: $0.runsData) }
    }

    var body: some View {
        Group {
            if historyItems.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "clock")
                        .font(.system(size: 40))
                        .foregroundColor(.primary.opacity(0.2))
                    Text(L10n.noTasks)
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

                        ForEach(historyItems) { item in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(SyncPresentationHelpers.statusColor(for: item.status))
                                    .frame(width: 8, height: 8)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.taskName)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.primary)

                                    Text(item.message ?? SyncPresentationHelpers.statusLabelText(for: item.status))
                                        .font(.system(size: 10))
                                        .foregroundColor(SyncPresentationHelpers.statusColor(for: item.status))
                                        .lineLimit(3)
                                }

                                Spacer()

                                HStack(spacing: 8) {
                                    Text(item.time, style: .time)
                                        .font(.system(size: 10))
                                        .foregroundColor(.primary.opacity(0.4))

                                    HoverIconButton(
                                        systemImage: "doc.on.doc",
                                        iconFontSize: 9,
                                        buttonSize: 18,
                                        baseColor: .primary.opacity(0.4),
                                        hoverColor: .primary,
                                        baseBackgroundColor: .primary.opacity(0.04),
                                        hoverBackgroundColor: .primary.opacity(0.12),
                                        baseBorderColor: .primary.opacity(0.08),
                                        hoverBorderColor: .primary.opacity(0.2),
                                        tooltip: L10n.copyHistoryHelp
                                    ) {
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
