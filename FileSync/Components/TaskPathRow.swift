//
//  TaskPathRow.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI
import AppKit

/// Interactive task path row that copies the full path to the clipboard when clicked
/// and maintains symmetric `NSCursor.pointingHand` push/pop pairing.
struct TaskPathRow: View {
    let label: String
    let icon: String
    let path: String
    let truncatedPath: String

    @State private var isHovered = false
    @State private var justCopied = false
    @State private var isCursorPushed = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        Button(action: copyPath) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.primary.opacity(0.3))
                    .frame(width: 32, alignment: .leading)

                Image(systemName: justCopied ? "checkmark" : icon)
                    .font(.system(size: 9))
                    .foregroundColor(justCopied ? .green : (isHovered ? .primary.opacity(0.9) : .primary.opacity(0.5)))
                    .frame(width: 12, alignment: .center)

                Text(justCopied ? L10n.copied : truncatedPath)
                    .foregroundColor(justCopied ? .green : (isHovered ? .primary.opacity(0.9) : .primary.opacity(0.5)))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(justCopied ? L10n.copied : path)
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                if !isCursorPushed {
                    NSCursor.pointingHand.push()
                    isCursorPushed = true
                }
            } else {
                if isCursorPushed {
                    NSCursor.pop()
                    isCursorPushed = false
                }
            }
        }
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isHovered)
    }

    private func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)

        withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
            justCopied = true
        }

        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                justCopied = false
            }
        }
    }
}
