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
        canvas: Color(hex: 0xF4F9FD),
        surface: Color(hex: 0xFFFFFF),
        rowHover: Color(hex: 0xE6F3FC),
        rowSelected: Color(hex: 0xD6ECFF),
        textPrimary: Color(hex: 0x0E1B2A),
        textSecondary: Color(hex: 0x2F4359),
        textMuted: Color(hex: 0x4E647B),
        borderControl: Color(hex: 0x5A728A),
        dividerSubtle: Color(hex: 0xD4E4F2),
        accentPrimary: Color(hex: 0x0369A1),
        accentPrimaryText: Color(hex: 0xFFFFFF),
        needsInputBg: Color(hex: 0xFEF3C7),
        needsInputFg: Color(hex: 0x78350F),
        inProgressBg: Color(hex: 0xD6ECFF),
        inProgressFg: Color(hex: 0x0C4A6E),
        completeBg: Color(hex: 0xCCFBF1),
        completeFg: Color(hex: 0x0F5149),
        errorBg: Color(hex: 0xFFE4E6),
        errorFg: Color(hex: 0x881337)
    )

    public static let dark = ThemePalette(
        mode: .dark,
        canvas: Color(hex: 0x0B131E),
        surface: Color(hex: 0x131E2E),
        rowHover: Color(hex: 0x1B2A40),
        rowSelected: Color(hex: 0x163654),
        textPrimary: Color(hex: 0xF0F7FC),
        textSecondary: Color(hex: 0xC8D9E8),
        textMuted: Color(hex: 0x8FA7BE),
        borderControl: Color(hex: 0x5E7791),
        dividerSubtle: Color(hex: 0x213247),
        accentPrimary: Color(hex: 0x98CEFE),
        accentPrimaryText: Color(hex: 0x091524),
        needsInputBg: Color(hex: 0x6B3410),
        needsInputFg: Color(hex: 0xFDE68A),
        inProgressBg: Color(hex: 0x123A5C),
        inProgressFg: Color(hex: 0x98CEFE),
        completeBg: Color(hex: 0x0F4441),
        completeFg: Color(hex: 0x89FFF1),
        errorBg: Color(hex: 0x631A2D),
        errorFg: Color(hex: 0xFECDD3)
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
