import AgentCore
import SwiftUI

public struct HooksSheetView: View {
    @ObservedObject var store: AppStore
    let palette: ThemePalette
    let scale: Double

    public init(store: AppStore, palette: ThemePalette, scale: Double) {
        self.store = store
        self.palette = palette
        self.scale = scale
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Agent Hooks")
                    .font(.system(size: 16 * scale, weight: .bold))
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Button("Done") {
                    store.isHooksSheetPresented = false
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                .keyboardShortcut(.cancelAction)
            }

            VStack(spacing: 8) {
                ForEach(store.hookStatuses) { item in
                    hookRow(item)
                }
            }

            HStack {
                Text("Custom agents: agentspace report --help")
                    .font(.system(size: 11.5 * scale, design: .monospaced))
                    .foregroundColor(palette.textMuted)
                    .textSelection(.enabled)
                Spacer()
                Text(AppVersion.current.shortDisplay)
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .foregroundColor(palette.textMuted)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .frame(minWidth: 460, idealWidth: 500)
        .background(palette.surface)
    }

    private func hookRow(_ item: HookTargetStatus) -> some View {
        let provider: AgentProvider = {
            switch item.target {
            case .claude: return .claude
            case .antigravity: return .antigravity
            case .codex: return .openai
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ProviderLogoBadge(provider: provider, palette: palette, size: 28 * min(scale, 1.3))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.target.displayName)
                            .font(.system(size: 13.5 * scale, weight: .semibold))
                            .foregroundColor(palette.textPrimary)

                        if item.isInstalled {
                            Text("✓ Active")
                                .font(.system(size: 10.5 * scale, weight: .semibold))
                                .foregroundColor(palette.completeFg)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 4).fill(palette.completeBg))
                        }
                    }

                    Text(item.configPath)
                        .font(.system(size: 11 * scale, design: .monospaced))
                        .foregroundColor(palette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if item.isInstalled {
                    Button("Remove") {
                        store.uninstallHook(for: item.target)
                    }
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                } else {
                    Button("Install") {
                        store.installHook(for: item.target)
                    }
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .primary, scale: scale))
                }
            }

            if let err = item.errorMessage {
                Text(err)
                    .font(.system(size: 11.5 * scale))
                    .foregroundColor(palette.errorFg)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.borderControl.opacity(0.45), lineWidth: 1))
    }
}
