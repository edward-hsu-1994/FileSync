//
//  HoverIconButton.swift
//  FileSync
//
//  Created by Edward Hsu on 2026/6/18.
//

import SwiftUI

/// Reusable icon button with hover background, border, color transitions, and macOS tooltip support.
struct HoverIconButton: View {
    let systemImage: String
    var iconFontSize: CGFloat = 10
    var iconFontWeight: Font.Weight = .regular
    var buttonSize: CGFloat = 20
    var cornerRadius: CGFloat = 4
    var isCircular: Bool = false
    var baseColor: Color = .primary.opacity(0.4)
    var hoverColor: Color = .primary
    var baseBackgroundColor: Color = .primary.opacity(0.04)
    var hoverBackgroundColor: Color = .primary.opacity(0.12)
    var baseBorderColor: Color? = .primary.opacity(0.08)
    var hoverBorderColor: Color? = .primary.opacity(0.2)
    let tooltip: String
    var isEnabled: Bool = true
    let action: () -> Void

    @State private var isHovered = false

    private var foregroundColor: Color {
        guard isEnabled else { return .gray.opacity(0.4) }
        return isHovered ? hoverColor : baseColor
    }

    private var backgroundColor: Color {
        guard isEnabled else { return .clear }
        return isHovered ? hoverBackgroundColor : baseBackgroundColor
    }

    private var borderColor: Color? {
        guard isEnabled else {
            return baseBorderColor == nil ? nil : .primary.opacity(0.04)
        }
        return isHovered ? hoverBorderColor : baseBorderColor
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconFontSize, weight: iconFontWeight))
                .foregroundColor(foregroundColor)
                .frame(width: buttonSize, height: buttonSize)
                .background {
                    if isCircular {
                        Circle()
                            .fill(backgroundColor)
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .fill(backgroundColor)
                    }
                }
                .overlay {
                    if let borderColor {
                        if isCircular {
                            Circle()
                                .stroke(borderColor, lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: cornerRadius)
                                .stroke(borderColor, lineWidth: 0.5)
                        }
                    }
                }
                .help(tooltip)
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .disabled(!isEnabled)
        .onHover { hovering in
            guard isEnabled else {
                isHovered = false
                return
            }
            withAnimation(.easeOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                isHovered = false
            }
        }
    }
}
