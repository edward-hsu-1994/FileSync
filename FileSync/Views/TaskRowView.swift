//
//  TaskRowView.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI
import AppKit

/// Renders a single synchronization task card using lightweight summary fields
/// overlaid with live `SyncCoordinator.ActiveSyncStatus` without decoding `runsData`.
struct TaskRowView: View {
    let dataModel: SyncTaskDataModel
    let activeStatus: SyncCoordinator.ActiveSyncStatus?

    let onStartSync: () -> Void
    let onCancelSync: () -> Void
    let onToggleEnabled: () -> Void
    let onDelete: () -> Void
    let onEdit: () -> Void

    @State private var isHovering = false
    @State private var isHoveringEllipsis = false
    @State private var showingDeleteConfirm = false
    @State private var isHoveringConfirmDelete = false
    @State private var isHoveringCancelDelete = false
    @State private var isErrorExpanded = false

    private var effectiveStatus: SyncRunStatus {
        activeStatus?.status ?? dataModel.lastRunStatus
    }

    private var effectiveProgress: Double {
        if let activeStatus {
            return activeStatus.progress
        }
        return effectiveStatus == .success ? 1.0 : 0.0
    }

    private var effectiveMessage: String? {
        activeStatus?.message ?? dataModel.lastRunMessage
    }

    private var isCancelling: Bool {
        activeStatus?.isCancelling ?? false
    }

    var body: some View {
        HStack(spacing: 12) {
            // Gradient Icon
            RoundedRectangle(cornerRadius: 10)
                .fill(SyncPresentationHelpers.statusGradient(for: effectiveStatus))
                .frame(width: 40, height: 40)
                .overlay(
                    Group {
                        if effectiveStatus == .syncing {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.8)
                                .brightness(1.0)
                        } else {
                            Image(systemName: SyncPresentationHelpers.statusIconName(for: effectiveStatus))
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                )

            VStack(alignment: .leading, spacing: 4) {
                // Task Name
                Text(dataModel.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                // Badges (Trigger and Status)
                HStack(spacing: 6) {
                    Text(SyncPresentationHelpers.shortTriggerBadgeText(for: dataModel.triggerType))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.blue.opacity(0.8))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.15))
                        .cornerRadius(3)
                        .help(SyncPresentationHelpers.triggerTypeBadgeText(for: dataModel.triggerType))

                    if !dataModel.isEnabled {
                        Text(L10n.statusDisabled)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.primary.opacity(0.4))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.1))
                            .cornerRadius(3)
                    }
                }

                // Paths display (vertical layout)
                VStack(alignment: .leading, spacing: 3) {
                    TaskPathRow(
                        label: L10n.labelSource,
                        icon: "folder",
                        path: dataModel.sourcePath,
                        truncatedPath: SyncPresentationHelpers.truncatePath(dataModel.sourcePath)
                    )
                    TaskPathRow(
                        label: L10n.labelDestination,
                        icon: "folder.badge.gearshape",
                        path: dataModel.destinationPath,
                        truncatedPath: SyncPresentationHelpers.truncatePath(dataModel.destinationPath)
                    )
                }
                .font(.system(size: 9))

                // Status message or Sync progress
                if effectiveStatus == .syncing {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(effectiveMessage ?? L10n.statusSyncing)
                                .font(.system(size: 10))
                                .foregroundColor(.blue)
                                .lineLimit(2)

                            Spacer()

                            Text("\(Int((effectiveProgress * 100).rounded()))%")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundColor(.blue.opacity(0.85))
                        }

                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color.primary.opacity(0.1))
                                    .frame(height: 3)

                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color.blue)
                                    .frame(width: geometry.size.width * CGFloat(max(0, min(1, effectiveProgress))), height: 3)
                                    .animation(.easeOut(duration: 0.2), value: effectiveProgress)
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(.top, 2)
                } else {
                    HStack(spacing: 4) {
                        Text(effectiveMessage ?? SyncPresentationHelpers.statusLabelText(for: effectiveStatus))
                            .lineLimit(effectiveStatus == .error && isErrorExpanded ? nil : 3)
                            .onTapGesture {
                                if effectiveStatus == .error {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        isErrorExpanded.toggle()
                                    }
                                }
                            }
                        if let lastSynced = dataModel.lastSyncedTime {
                            Text("•")
                            Text("\(lastSynced, style: .relative)\(L10n.agoSuffix)")
                        }
                    }
                    .font(.system(size: 10))
                    .foregroundColor(SyncPresentationHelpers.statusColor(for: effectiveStatus))
                }
            }

            Spacer()

            // Actions
            if showingDeleteConfirm {
                HStack(spacing: 6) {
                    // Cancel Button
                    Button(action: {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            showingDeleteConfirm = false
                        }
                    }) {
                        Text(L10n.cancel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.primary.opacity(isHoveringCancelDelete ? 0.9 : 0.6))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringCancelDelete ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.primary.opacity(isHoveringCancelDelete ? 0.2 : 0.08), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringCancelDelete = hovering
                    }

                    // Delete Confirm Button
                    Button(action: {
                        withAnimation {
                            showingDeleteConfirm = false
                            onDelete()
                        }
                    }) {
                        Text(L10n.menuDelete)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringConfirmDelete ? Color.red : Color.red.opacity(0.8))
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        isHoveringConfirmDelete = hovering
                    }
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                HStack(spacing: 4) {
                    // Play / Stop Sync
                    if effectiveStatus == .syncing {
                        HoverIconButton(
                            systemImage: "stop.fill",
                            iconFontSize: 11,
                            buttonSize: 20,
                            baseColor: .red.opacity(0.8),
                            hoverColor: .red,
                            baseBackgroundColor: .primary.opacity(0.04),
                            hoverBackgroundColor: .primary.opacity(0.15),
                            baseBorderColor: .primary.opacity(0.08),
                            hoverBorderColor: .primary.opacity(0.25),
                            tooltip: L10n.stopSync,
                            isEnabled: !isCancelling,
                            action: onCancelSync
                        )
                    } else {
                        HoverIconButton(
                            systemImage: "arrow.triangle.2.circlepath",
                            iconFontSize: 11,
                            buttonSize: 20,
                            baseColor: .green.opacity(0.8),
                            hoverColor: .green,
                            baseBackgroundColor: .primary.opacity(0.04),
                            hoverBackgroundColor: .primary.opacity(0.15),
                            baseBorderColor: .primary.opacity(0.08),
                            hoverBorderColor: .primary.opacity(0.25),
                            tooltip: L10n.syncNow,
                            isEnabled: dataModel.isEnabled,
                            action: onStartSync
                        )
                    }

                    // Context Menu Option Button (Three dots)
                    Menu {
                        taskContextMenuItems
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10))
                            .foregroundColor(isHoveringEllipsis ? .primary : .primary.opacity(0.4))
                            .frame(width: 20, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(isHoveringEllipsis ? Color.primary.opacity(0.15) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.primary.opacity(isHoveringEllipsis ? 0.25 : 0.08), lineWidth: 0.5)
                            )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 20, height: 20)
                    .buttonStyle(.plain)
                    .help(L10n.moreOptions)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.15)) {
                            isHoveringEllipsis = hovering
                        }
                    }
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isHovering ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 1)
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .contextMenu {
            taskContextMenuItems
        }
    }

    @ViewBuilder
    private var taskContextMenuItems: some View {
        Button(L10n.menuRunSync) {
            onStartSync()
        }
        .disabled(!dataModel.isEnabled || effectiveStatus == .syncing)

        Button(dataModel.isEnabled ? L10n.menuToggleDisable : L10n.menuToggleEnable) {
            onToggleEnabled()
        }

        if effectiveStatus == .error, let message = effectiveMessage, !message.isEmpty {
            Button(L10n.copyErrorDetails) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(message, forType: .string)
            }
        }

        Divider()

        Button(L10n.menuOpenSource) {
            SyncPresentationHelpers.openInFinder(
                path: dataModel.sourcePath,
                bookmark: dataModel.sourceBookmark
            )
        }
        Button(L10n.menuOpenDestination) {
            SyncPresentationHelpers.openInFinder(
                path: dataModel.destinationPath,
                bookmark: dataModel.destinationBookmark
            )
        }

        Divider()

        Button(L10n.menuEdit) {
            onEdit()
        }
        Button(L10n.menuDelete, role: .destructive) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                showingDeleteConfirm = true
            }
        }
    }
}
