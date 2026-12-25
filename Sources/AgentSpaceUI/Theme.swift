import AgentCore
import AppKit
import SwiftUI

public struct ThemePalette {
    public let mode: AppThemeMode
    public let canvas: Color
    public let surface: Color
    public let rowHover: Color
    public let rowSelected: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let borderControl: Color
    public let dividerSubtle: Color
    public let accentPrimary: Color
    public let accentPrimaryText: Color

    public let needsInputBg: Color
    public let needsInputFg: Color
    public let inProgressBg: Color
    public let inProgressFg: Color
    public let completeBg: Color
    public let completeFg: Color
    public let errorBg: Color
    public let errorFg: Color

    public static let light = ThemePalette(
        mode: .light,
        canvas: Color(hex: 0xF4F5F7),
        surface: Color(hex: 0xFFFFFF),
        rowHover: Color(hex: 0xE8ECF2),
        rowSelected: Color(hex: 0xDBEAFE),
        textPrimary: Color(hex: 0x111827),
        textSecondary: Color(hex: 0x374151),
        textMuted: Color(hex: 0x4B5563),
        borderControl: Color(hex: 0x64748B),
        dividerSubtle: Color(hex: 0xD1D5DB),
        accentPrimary: Color(hex: 0x1D4ED8),
        accentPrimaryText: Color(hex: 0xFFFFFF),
        needsInputBg: Color(hex: 0xFEF3C7),
        needsInputFg: Color(hex: 0x78350F),
        inProgressBg: Color(hex: 0xDBEAFE),
        inProgressFg: Color(hex: 0x1E3A8A),
        completeBg: Color(hex: 0xD1FAE5),
        completeFg: Color(hex: 0x064E3B),
        errorBg: Color(hex: 0xFEE2E2),
        errorFg: Color(hex: 0x7F1D1D)
    )

    public static let dark = ThemePalette(
        mode: .dark,
        canvas: Color(hex: 0x111317),
        surface: Color(hex: 0x1A1D24),
        rowHover: Color(hex: 0x222733),
        rowSelected: Color(hex: 0x1E3A8A),
        textPrimary: Color(hex: 0xF3F4F6),
        textSecondary: Color(hex: 0xD1D5DB),
        textMuted: Color(hex: 0x9CA3AF),
        borderControl: Color(hex: 0x6B7280),
        dividerSubtle: Color(hex: 0x2A2F3A),
        accentPrimary: Color(hex: 0x60A5FA),
        accentPrimaryText: Color(hex: 0x0B1120),
        needsInputBg: Color(hex: 0x78350F),
        needsInputFg: Color(hex: 0xFEF3C7),
        inProgressBg: Color(hex: 0x1E3A8A),
        inProgressFg: Color(hex: 0xDBEAFE),
        completeBg: Color(hex: 0x064E3B),
        completeFg: Color(hex: 0xD1FAE5),
        errorBg: Color(hex: 0x7F1D1D),
        errorFg: Color(hex: 0xFEE2E2)
    )

    public static func forMode(_ mode: AppThemeMode) -> ThemePalette {
        mode == .dark ? .dark : .light
    }

    public func statusColors(for status: AgentRunStatus) -> (bg: Color, fg: Color) {
        switch status {
        case .needsInput: return (needsInputBg, needsInputFg)
        case .inProgress: return (inProgressBg, inProgressFg)
        case .completed: return (completeBg, completeFg)
        case .error: return (errorBg, errorFg)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

public struct PointerCursorModifier: ViewModifier {
    let isEnabled: Bool

    public func body(content: Content) -> some View {
        content.onHover { hovering in
            if hovering {
                (isEnabled ? NSCursor.pointingHand : NSCursor.operationNotAllowed).set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

extension View {
    public func pointerCursor(enabled: Bool = true) -> some View {
        modifier(PointerCursorModifier(isEnabled: enabled))
    }
}

public struct InspectorButtonStyle: ButtonStyle {
    public enum RoleKind {
        case primary
        case secondary
        case quiet
    }

    let palette: ThemePalette
    let kind: RoleKind
    let scale: Double
    let isEnabled: Bool

    @State private var isHovered = false

    public init(palette: ThemePalette, kind: RoleKind = .secondary, scale: Double = 1.0, isEnabled: Bool = true) {
        self.palette = palette
        self.kind = kind
        self.scale = scale
        self.isEnabled = isEnabled
    }

    public func makeBody(configuration: Configuration) -> some View {
        let bg: Color = {
            if !isEnabled {
                return palette.canvas.opacity(0.5)
            }
            switch kind {
            case .primary:
                if configuration.isPressed { return palette.accentPrimary.opacity(0.82) }
                if isHovered { return palette.accentPrimary.opacity(0.92) }
                return palette.accentPrimary
            case .secondary:
                if configuration.isPressed { return palette.rowHover.opacity(0.9) }
                if isHovered { return palette.rowHover }
                return palette.surface
            case .quiet:
                if configuration.isPressed { return palette.rowHover }
                if isHovered { return palette.rowHover.opacity(0.75) }
                return Color.clear
            }
        }()

        let fg: Color = {
            if !isEnabled { return palette.textMuted }
            return kind == .primary ? palette.accentPrimaryText : palette.textPrimary
        }()

        let border: Color = {
            switch kind {
            case .primary:
                return isEnabled ? palette.accentPrimary : palette.borderControl.opacity(0.45)
            case .secondary:
                return isEnabled ? palette.borderControl.opacity(0.75) : palette.borderControl.opacity(0.35)
            case .quiet:
                return isHovered && isEnabled ? palette.borderControl.opacity(0.6) : Color.clear
            }
        }()

        return configuration.label
            .font(.system(size: 12 * scale, weight: kind == .primary ? .semibold : .medium))
            .foregroundColor(fg)
            .padding(.horizontal, 10 * min(scale, 1.3))
            .padding(.vertical, 5 * min(scale, 1.3))
            .frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(bg))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(border, lineWidth: isHovered && isEnabled ? 1.5 : 1.0)
            )
            .opacity(isEnabled ? 1.0 : 0.65)
            .onHover { hovering in
                isHovered = hovering
                if hovering {
                    (isEnabled ? NSCursor.pointingHand : NSCursor.operationNotAllowed).set()
                } else {
                    NSCursor.arrow.set()
                }
            }
    }
}

public struct StatusBadgeView: View {
    let status: AgentRunStatus
    let palette: ThemePalette
    let scale: Double
    let compact: Bool

    public init(status: AgentRunStatus, palette: ThemePalette, scale: Double, compact: Bool = false) {
        self.status = status
        self.palette = palette
        self.scale = scale
        self.compact = compact
    }

    public var body: some View {
        let pair = palette.statusColors(for: status)
        let text = compact ? status.touchBarShortLabel : status.label
        HStack(spacing: 4) {
            Text(status.symbolText)
                .font(.system(size: (compact ? 10.5 : 11.5) * scale, weight: .bold, design: .monospaced))
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: (compact ? 10.5 : 11.5) * scale, weight: .semibold))
        }
        .foregroundColor(pair.fg)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 3.5)
        .background(RoundedRectangle(cornerRadius: 5).fill(pair.bg))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(pair.fg.opacity(0.35), lineWidth: 1)
        )
    }
}
