import AgentCore
import AppKit
import SwiftUI

public struct InspectorWindowView: View {
    @ObservedObject var store: AppStore
    @State private var isCompactRosterExpanded: Bool = true

    private var palette: ThemePalette {
        ThemePalette.forMode(store.themeMode)
    }

    private var scale: Double {
        store.textZoom.rawValue
    }

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 680
            VStack(spacing: 0) {
                toolbarBar(isCompact: isCompact)

                if let err = store.errorBannerMessage {
                    noticeStrip(text: err, isError: true, onDismiss: { store.errorBannerMessage = nil })
                } else if !store.warnings.isEmpty {
                    noticeStrip(
                        text: store.warnings.joined(separator: " · "),
                        isError: true,
                        onRetry: { store.refreshNow(userInitiated: true) }
                    )
                } else if let info = store.statusBannerMessage {
                    noticeStrip(text: info, isError: false, onDismiss: { store.statusBannerMessage = nil })
                }

                Rectangle()
                    .fill(palette.dividerSubtle)
                    .frame(height: 1)

                if store.isInitialLoading {
                    loadingView
                } else if store.sessions.isEmpty {
                    emptyView
                } else if isCompact {
                    compactBody
                } else {
                    splitBody(totalWidth: geo.size.width)
                }
            }
            .background(palette.canvas)
            .foregroundColor(palette.textPrimary)
        }
        .frame(minWidth: 500, minHeight: 420)
        .sheet(isPresented: $store.isHooksSheetPresented) {
            HooksSheetView(store: store, palette: palette, scale: scale)
        }
    }

    private func toolbarBar(isCompact: Bool) -> some View {
        HStack(spacing: 8) {
            if isCompact && !store.sessions.isEmpty {
                Button(action: { isCompactRosterExpanded.toggle() }) {
                    Image(systemName: "sidebar.left")
                        .accessibilityHidden(true)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                .accessibilityLabel(isCompactRosterExpanded ? "Hide sidebar" : "Show sidebar")
                .accessibilityValue(isCompactRosterExpanded ? "Expanded" : "Collapsed")
            }

            HStack(spacing: 4) {
                ForEach(SessionFilter.allCases) { bucket in
                    filterPill(bucket)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button(action: { store.toggleGlobalTouchBar() }) {
                    HStack(spacing: 5) {
                        Image(nsImage: ProviderIcons.appBarNSImage(
                            size: 14,
                            color: store.isGlobalTouchBarPinned
                                ? (palette.mode == .dark
                                    ? NSColor(srgbRed: 0.035, green: 0.082, blue: 0.141, alpha: 1.0)
                                    : .white)
                                : (palette.mode == .dark
                                    ? NSColor(srgbRed: 0.941, green: 0.969, blue: 0.988, alpha: 1.0)
                                    : NSColor(srgbRed: 0.055, green: 0.106, blue: 0.165, alpha: 1.0)),
                            isTemplate: false,
                            colorful: false
                        ))
                        .accessibilityHidden(true)
                        Text(store.isGlobalTouchBarPinned ? "Touch Bar On" : "Touch Bar Off")
                    }
                }
                .buttonStyle(InspectorButtonStyle(
                    palette: palette,
                    kind: store.isGlobalTouchBarPinned ? .primary : .secondary,
                    scale: scale,
                    isEnabled: store.isTouchBarBridgeAvailable
                ))
                .disabled(!store.isTouchBarBridgeAvailable)
                .accessibilityLabel("Toggle global left Touch Bar strip")

                Button("Hooks") {
                    store.refreshHookStatuses()
                    store.isHooksSheetPresented = true
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                .accessibilityLabel("Configure agent hooks")

                Button(action: { store.refreshNow(userInitiated: true) }) {
                    Image(systemName: "arrow.clockwise")
                        .accessibilityHidden(true)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale, isEnabled: !store.isScanning))
                .disabled(store.isScanning)
                .accessibilityLabel("Refresh running agents")

                Button(action: { store.toggleTheme() }) {
                    Image(systemName: store.themeMode == .dark ? "sun.max" : "moon")
                        .accessibilityHidden(true)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                .accessibilityLabel("Switch to \(store.themeMode == .dark ? "Light" : "Dark") theme")

                Button(action: { store.cycleZoom() }) {
                    Text(store.textZoom == .pct100 ? "Aa" : store.textZoom.label)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                .contextMenu {
                    ForEach(TextZoomScale.allCases) { zoom in
                        Button(store.textZoom == zoom ? "✓ \(zoom.label)" : zoom.label) {
                            store.textZoom = zoom
                        }
                    }
                }
                .accessibilityLabel("Cycle text size, currently \(store.textZoom.label)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surface)
    }

    private func filterPill(_ bucket: SessionFilter) -> some View {
        let isActive = store.filter == bucket
        let count = store.count(for: bucket)
        let shortTitle: String = {
            switch bucket {
            case .all: return "All"
            case .needsInput: return "Input"
            case .inProgress: return "Active"
            case .completed: return "Done"
            }
        }()

        return Button(action: { store.filter = bucket }) {
            HStack(spacing: 4) {
                Text(shortTitle)
                    .font(.system(size: 12 * scale, weight: isActive ? .semibold : .medium))
                if count > 0 || bucket == .all {
                    Text("\(count)")
                        .font(.system(size: 11 * scale, weight: .semibold, design: .monospaced))
                        .opacity(isActive ? 0.95 : 0.75)
                }
            }
            .foregroundColor(isActive ? palette.accentPrimaryText : palette.textPrimary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isActive ? palette.accentPrimary : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isActive ? palette.accentPrimary : palette.borderControl.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor(enabled: true)
        .accessibilityLabel("\(bucket.title), \(count) sessions")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func noticeStrip(
        text: String,
        isError: Bool,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        let bg = isError ? palette.errorBg : palette.inProgressBg
        let fg = isError ? palette.errorFg : palette.inProgressFg
        return HStack(spacing: 10) {
            Text(text)
                .font(.system(size: 12 * scale, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let onRetry = onRetry {
                Button("Retry", action: onRetry)
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
            }
            if let onDismiss = onDismiss {
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .quiet, scale: scale))
            }
        }
        .foregroundColor(fg)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(bg)
    }

    private var loadingView: some View {
        VStack(spacing: 8) {
            Text("Scanning running agents...")
                .font(.system(size: 14 * scale, weight: .medium))
                .foregroundColor(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyView: some View {
        VStack(spacing: 14) {
            Image(nsImage: ProviderIcons.appBundleIconNSImage(size: 44))
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

            Text("No active agents")
                .font(.system(size: 16 * scale, weight: .semibold))
                .foregroundColor(palette.textPrimary)

            Text("Claude, Codex, and Antigravity sessions appear automatically.")
                .font(.system(size: 12.5 * scale))
                .foregroundColor(palette.textMuted)
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                Button("Setup Hooks") {
                    store.refreshHookStatuses()
                    store.isHooksSheetPresented = true
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .primary, scale: scale))

                Button("Preview [SIMULATED]") {
                    store.loadSimulatedSessions()
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
            }

            Text("AgentSpace \(AppVersion.current.shortDisplay)")
                .font(.system(size: 11 * scale, design: .monospaced))
                .foregroundColor(palette.textMuted)
                .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func splitBody(totalWidth: CGFloat) -> some View {
        let sidebarWidth = min(max(245, totalWidth * 0.30), 320)
        return HStack(spacing: 0) {
            sidebarView
                .frame(width: sidebarWidth)

            Rectangle()
                .fill(palette.dividerSubtle)
                .frame(width: 1)

            detailView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var compactBody: some View {
        VStack(spacing: 0) {
            if isCompactRosterExpanded {
                sidebarView
                    .frame(maxHeight: 200)
                Rectangle()
                    .fill(palette.dividerSubtle)
                    .frame(height: 1)
            }
            detailView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Filter")
                    .font(.system(size: 11.5 * scale, weight: .medium))
                    .foregroundColor(palette.textMuted)

                TextField("Project or task", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5 * scale))
                    .foregroundColor(palette.textPrimary)
                    .accessibilityLabel("Filter sessions by project or task")

                if !store.searchQuery.isEmpty {
                    Button(action: { store.searchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(palette.textMuted)
                            .accessibilityHidden(true)
                    }
                    .buttonStyle(.plain)
                    .pointerCursor(enabled: true)
                    .accessibilityLabel("Clear filter text")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(palette.surface)
            .overlay(
                Rectangle()
                    .fill(palette.dividerSubtle)
                    .frame(height: 1),
                alignment: .bottom
            )

            if store.filteredSessions.isEmpty {
                VStack(spacing: 8) {
                    Text("No matching sessions")
                        .font(.system(size: 12.5 * scale, weight: .medium))
                        .foregroundColor(palette.textSecondary)
                    Button("Reset") {
                        store.filter = .all
                        store.searchQuery = ""
                    }
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(store.filteredSessions) { session in
                            SessionRowButton(
                                session: session,
                                isSelected: store.selectedSession?.id == session.id,
                                palette: palette,
                                scale: scale,
                                onSelect: { store.selectSession(id: session.id) }
                            )
                        }
                    }
                    .padding(6)
                }
            }

            Rectangle()
                .fill(palette.dividerSubtle)
                .frame(height: 1)

            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    Button("Clear Done") {
                        store.clearCompleted()
                    }
                    .buttonStyle(InspectorButtonStyle(
                        palette: palette,
                        kind: .quiet,
                        scale: scale * 0.95,
                        isEnabled: store.hasCompletedSessions
                    ))
                    .disabled(!store.hasCompletedSessions)

                    Spacer()

                    if store.hasSimulatedSessions {
                        Button("Clear Demo") {
                            store.clearSimulatedSessions()
                        }
                        .buttonStyle(InspectorButtonStyle(palette: palette, kind: .quiet, scale: scale * 0.95))
                    } else {
                        Button("Demo") {
                            store.loadSimulatedSessions()
                        }
                        .buttonStyle(InspectorButtonStyle(palette: palette, kind: .quiet, scale: scale * 0.95))
                        .accessibilityLabel("Load simulated demo sessions")
                    }
                }

                HStack {
                    Text("AgentSpace \(AppVersion.current.shortDisplay)")
                        .font(.system(size: 10.5 * scale, design: .monospaced))
                        .foregroundColor(palette.textMuted)
                        .accessibilityLabel("AgentSpace version \(AppVersion.current.shortVersion)")
                    Spacer()
                }
                .padding(.horizontal, 10 * min(scale * 0.95, 1.3))
                .padding(.bottom, 2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(palette.canvas)
    }

    private var detailView: some View {
        Group {
            if let session = store.selectedSession {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        detailHeader(session)

                        if session.status == .needsInput {
                            needsInputBox(session)
                        }

                        taskBlock(session)

                        if session.status != .needsInput, let step = session.currentStep, !step.isEmpty {
                            latestStepBlock(step: step, isCompleted: session.status == .completed)
                        }

                        if !session.recentEvents.isEmpty {
                            activityBlock(session)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(palette.surface)
            } else {
                Text("Select an agent")
                    .font(.system(size: 13.5 * scale))
                    .foregroundColor(palette.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.surface)
            }
        }
    }

    private func detailHeader(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ProviderLogoBadge(provider: session.provider, palette: palette, size: 36 * min(scale, 1.35))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(session.effectiveTitle)
                            .font(.system(size: 18 * scale, weight: .bold))
                            .foregroundColor(palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        StatusBadgeView(status: session.status, palette: palette, scale: scale)
                    }

                    HStack(alignment: .center, spacing: 6) {
                        if let branch = session.gitBranch, !branch.isEmpty {
                            Text(branch)
                                .font(.system(size: 11 * scale, weight: .semibold, design: .monospaced))
                                .foregroundColor(palette.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 4).fill(palette.canvas))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(palette.borderControl.opacity(0.45), lineWidth: 1)
                                )
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }

                        Text(metadataLine(for: session))
                            .font(.system(size: 11.5 * scale, design: .monospaced))
                            .foregroundColor(palette.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Button("Go to Terminal") {
                    store.goToTerminal(for: session)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .primary, scale: scale))
                .help(session.terminalApp.map { "Focus \($0)" } ?? "Focus terminal window")

                if session.workspacePath != nil {
                    Button("Open Folder") {
                        store.revealWorkspace(for: session)
                    }
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                }

                if session.transcriptPath != nil {
                    Button("Session Log") {
                        store.revealTranscript(for: session)
                    }
                    .buttonStyle(InspectorButtonStyle(palette: palette, kind: .secondary, scale: scale))
                }

                Spacer()

                Button("Dismiss") {
                    store.dismissSession(session)
                }
                .buttonStyle(InspectorButtonStyle(palette: palette, kind: .quiet, scale: scale))
            }
        }
    }

    private func metadataLine(for session: AgentSession) -> String {
        var items: [String] = [session.provider.displayName]
        if let model = session.modelName, !model.isEmpty {
            items.append(model)
        }
        if session.workspacePath != nil {
            items.append(session.workspaceDisplayPath)
        }
        if let term = session.terminalApp, !term.isEmpty {
            if let tty = session.tty, !tty.isEmpty {
                items.append("\(term) (\(tty))")
            } else {
                items.append(term)
            }
        } else if let tty = session.tty, !tty.isEmpty {
            items.append(tty)
        }
        if let pid = session.pid {
            items.append("PID \(pid)")
        }
        items.append(Self.relativeTime(session.updatedAt))
        return items.joined(separator: " · ")
    }

    private func needsInputBox(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Waiting for Input")
                .font(.system(size: 11.5 * scale, weight: .bold))
                .foregroundColor(palette.needsInputFg)

            Text(session.currentStep ?? session.statusReason)
                .font(.system(size: 13 * scale, weight: .medium))
                .foregroundColor(palette.needsInputFg)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(palette.needsInputBg))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(palette.needsInputFg.opacity(0.4), lineWidth: 1)
        )
    }

    private func taskBlock(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Task")
                .font(.system(size: 11.5 * scale, weight: .semibold))
                .foregroundColor(palette.textMuted)

            Text(session.taskPrompt)
                .font(.system(size: 13.5 * scale))
                .foregroundColor(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func latestStepBlock(step: String, isCompleted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(isCompleted ? "Result" : "Current Step")
                .font(.system(size: 11.5 * scale, weight: .semibold))
                .foregroundColor(palette.textMuted)

            Text(step)
                .font(.system(size: 12.5 * scale, design: .monospaced))
                .foregroundColor(palette.textPrimary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.canvas))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func activityBlock(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(palette.dividerSubtle)
                .frame(height: 1)
                .padding(.bottom, 6)

            Text("Activity")
                .font(.system(size: 11.5 * scale, weight: .semibold))
                .foregroundColor(palette.textMuted)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(session.recentEvents.suffix(10).reversed())) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Self.shortTime(event.timestamp))
                            .font(.system(size: 11 * scale, design: .monospaced))
                            .foregroundColor(palette.textMuted)
                            .frame(width: 56 * scale, alignment: .leading)

                        Text(event.kind)
                            .font(.system(size: 11 * scale, weight: .medium, design: .monospaced))
                            .foregroundColor(palette.textSecondary)
                            .frame(width: 56 * scale, alignment: .leading)

                        Text(event.summary)
                            .font(.system(size: 12 * scale))
                            .foregroundColor(palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    fileprivate static func relativeTime(_ date: Date) -> String {
        let delta = max(0, Int(Date().timeIntervalSince(date)))
        if delta < 5 { return "now" }
        if delta < 60 { return "\(delta)s" }
        if delta < 3600 { return "\(delta / 60)m" }
        return "\(delta / 3600)h"
    }

    private static let shortTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private static func shortTime(_ date: Date) -> String {
        shortTimeFormatter.string(from: date)
    }
}

private struct SessionRowButton: View {
    let session: AgentSession
    let isSelected: Bool
    let palette: ThemePalette
    let scale: Double
    let onSelect: () -> Void

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let rowBg: Color = {
            if isSelected { return palette.rowSelected }
            if isHovered { return palette.rowHover }
            return Color.clear
        }()

        let titleColor: Color = (isSelected && palette.mode == .dark) ? Color(hex: 0xF0F7FC) : palette.textPrimary
        let subColor: Color = (isSelected && palette.mode == .dark) ? Color(hex: 0xDCEBF7) : palette.textSecondary

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 10) {
                ProviderLogoBadge(provider: session.provider, palette: palette, size: 28 * min(scale, 1.3))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(session.effectiveTitle)
                            .font(.system(size: 13 * scale, weight: isSelected ? .bold : .semibold))
                            .foregroundColor(titleColor)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text(InspectorWindowView.relativeTime(session.updatedAt))
                            .font(.system(size: 11 * scale, design: .monospaced))
                            .foregroundColor(subColor)
                    }

                    if let branch = session.gitBranch, !branch.isEmpty {
                        Text(branch)
                            .font(.system(size: 10.5 * scale, weight: .medium, design: .monospaced))
                            .foregroundColor(subColor.opacity(0.9))
                            .lineLimit(1)
                    }

                    HStack(alignment: .center, spacing: 6) {
                        StatusBadgeView(status: session.status, palette: palette, scale: scale, compact: true)

                        Text(session.currentStep ?? session.taskPrompt)
                            .font(.system(size: 11.5 * scale))
                            .foregroundColor(subColor)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 6).fill(rowBg))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isFocused || isSelected ? palette.accentPrimary : Color.clear,
                        lineWidth: isFocused ? 2.0 : 1.25
                    )
            )
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .accessibilityLabel("\(session.provider.displayName), \(session.effectiveTitle), \(session.status.label). \(session.currentStep ?? session.taskPrompt)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
