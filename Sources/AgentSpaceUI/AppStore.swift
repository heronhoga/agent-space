import AgentCore
import AppKit
import Combine
import CoreServices
import Foundation

public enum SessionFilter: String, CaseIterable, Identifiable {
    case all
    case needsInput
    case inProgress
    case completed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All"
        case .needsInput: return "Needs Input"
        case .inProgress: return "In Progress"
        case .completed: return "Complete"
        }
    }

    public func matches(_ status: AgentRunStatus) -> Bool {
        switch self {
        case .all: return true
        case .needsInput: return status == .needsInput
        case .inProgress: return status == .inProgress
        case .completed: return status == .completed || status == .error
        }
    }
}

public enum AppThemeMode: String, CaseIterable, Identifiable {
    case light
    case dark

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum TextZoomScale: Double, CaseIterable, Identifiable {
    case pct100 = 1.0
    case pct125 = 1.25
    case pct150 = 1.5
    case pct200 = 2.0

    public var id: Double { rawValue }

    public var label: String {
        "\(Int(rawValue * 100))%"
    }
}

@MainActor
public final class AppStore: ObservableObject {
    @Published public private(set) var sessions: [AgentSession] = []
    @Published public private(set) var warnings: [String] = []
    @Published public private(set) var isInitialLoading: Bool = true
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var lastScanAt: Date?

    @Published public var selectedSessionID: String?
    @Published public var filter: SessionFilter = .all
    @Published public var searchQuery: String = ""
    @Published public var themeMode: AppThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: "agentspace.themeMode")
        }
    }
    @Published public var textZoom: TextZoomScale {
        didSet {
            UserDefaults.standard.set(textZoom.rawValue, forKey: "agentspace.textZoom")
        }
    }
    @Published public var isGlobalTouchBarPinned: Bool {
        didSet {
            UserDefaults.standard.set(isGlobalTouchBarPinned, forKey: "agentspace.globalPinned")
        }
    }

    @Published public var isHooksSheetPresented: Bool = false
    @Published public private(set) var hookStatuses: [HookTargetStatus] = []
    @Published public private(set) var isLaunchAtLoginEnabled: Bool = false
    @Published public var statusBannerMessage: String?
    @Published public var errorBannerMessage: String?

    public let coordinator: AgentCoordinator
    public let hookInstaller: HookInstaller
    public let launchAtLogin: LaunchAtLoginManager
    public let isTouchBarBridgeAvailable: Bool

    public var onSessionsUpdated: (([AgentSession]) -> Void)?
    public var onPinToggleRequested: ((Bool) -> Void)?

    private var reconcileTimer: Timer?
    private var debounceWorkItem: DispatchWorkItem?
    private var fsWatcher: RecursiveDirectoryWatcher?
    private var isDiscoveryInFlight: Bool = false
    private var needsFollowUpScan: Bool = false
    private var currentReconcileInterval: TimeInterval = 0
    private var lastDebouncedDispatchAt: Date = .distantPast

    public init(
        coordinator: AgentCoordinator = AgentCoordinator(),
        hookInstaller: HookInstaller = HookInstaller(),
        launchAtLogin: LaunchAtLoginManager = LaunchAtLoginManager()
    ) {
        self.coordinator = coordinator
        self.hookInstaller = hookInstaller
        self.launchAtLogin = launchAtLogin
        self.isTouchBarBridgeAvailable = DFRBridge.shared.isAvailable

        if let savedTheme = UserDefaults.standard.string(forKey: "agentspace.themeMode")
            ?? UserDefaults.standard.string(forKey: "agentTouchBar.themeMode"),
           let parsedTheme = AppThemeMode(rawValue: savedTheme) {
            self.themeMode = parsedTheme
        } else {
            let isSystemDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            self.themeMode = isSystemDark ? .dark : .light
        }

        let savedZoom = UserDefaults.standard.double(forKey: "agentspace.textZoom")
        let legacyZoom = UserDefaults.standard.double(forKey: "agentTouchBar.textZoom")
        self.textZoom = TextZoomScale(rawValue: savedZoom > 0 ? savedZoom : legacyZoom) ?? .pct100

        if UserDefaults.standard.object(forKey: "agentspace.globalPinned") != nil {
            self.isGlobalTouchBarPinned = UserDefaults.standard.bool(forKey: "agentspace.globalPinned")
        } else if UserDefaults.standard.object(forKey: "agentTouchBar.globalPinned") != nil {
            self.isGlobalTouchBarPinned = UserDefaults.standard.bool(forKey: "agentTouchBar.globalPinned")
        } else {
            self.isGlobalTouchBarPinned = true
        }

        self.hookStatuses = hookInstaller.inspectAll()
        self.isLaunchAtLoginEnabled = launchAtLogin.isEnabled
    }

    public var filteredSessions: [AgentSession] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sessions.filter { session in
            guard filter.matches(session.status) else { return false }
            guard !q.isEmpty else { return true }
            return session.effectiveTitle.lowercased().contains(q)
                || (session.gitBranch?.lowercased().contains(q) ?? false)
                || session.provider.displayName.lowercased().contains(q)
                || session.taskPrompt.lowercased().contains(q)
                || (session.currentStep?.lowercased().contains(q) ?? false)
                || (session.workspacePath?.lowercased().contains(q) ?? false)
        }
    }

    public var selectedSession: AgentSession? {
        if let id = selectedSessionID, let exact = sessions.first(where: { $0.id == id }) {
            return exact
        }
        return filteredSessions.first ?? sessions.first
    }

    public var hasCompletedSessions: Bool {
        sessions.contains { $0.status == .completed || $0.status == .error }
    }

    public var hasSimulatedSessions: Bool {
        sessions.contains { $0.isSimulated }
    }

    public func count(for bucket: SessionFilter) -> Int {
        sessions.filter { bucket.matches($0.status) }.count
    }

    public func startMonitoring() {
        try? coordinator.eventStore.ensureDirectories()
        setupFileSystemWatcher()
        refreshNow(userInitiated: false, includeProcessScan: true)
        rescheduleFallbackTimer()
    }

    public func stopMonitoring() {
        reconcileTimer?.invalidate()
        reconcileTimer = nil
        currentReconcileInterval = 0
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        fsWatcher?.stop()
        fsWatcher = nil
    }

    public func refreshNow(userInitiated: Bool = false, includeProcessScan: Bool = true) {
        if isDiscoveryInFlight {
            needsFollowUpScan = true
            return
        }
        isDiscoveryInFlight = true
        if userInitiated || isInitialLoading {
            isScanning = true
        }
        needsFollowUpScan = false
        let coord = self.coordinator
        let priority: TaskPriority = (userInitiated || isInitialLoading) ? .userInitiated : .utility

        Task.detached(priority: priority) {
            let snapshot = coord.discoverNow(includeProcessScan: includeProcessScan)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                let sessionsChanged = snapshot.sessions != self.sessions
                let wasInitialLoad = self.isInitialLoading

                if sessionsChanged || wasInitialLoad {
                    self.sessions = snapshot.sessions
                }
                if snapshot.warnings != self.warnings {
                    self.warnings = snapshot.warnings
                }
                self.lastScanAt = snapshot.lastScanAt
                self.isInitialLoading = false
                self.isScanning = false
                self.isDiscoveryInFlight = false

                if let currentID = self.selectedSessionID,
                   snapshot.sessions.contains(where: { $0.id == currentID }) {
                    // Preserve active selection.
                } else {
                    self.selectedSessionID = snapshot.sessions.first?.id
                }

                if sessionsChanged || wasInitialLoad {
                    self.onSessionsUpdated?(snapshot.sessions)
                }

                self.rescheduleFallbackTimer()

                if self.needsFollowUpScan {
                    self.needsFollowUpScan = false
                    self.refreshNow(userInitiated: false, includeProcessScan: false)
                }
            }
        }
    }

    public func selectSession(id: String) {
        if let target = sessions.first(where: { $0.id == id }), !filter.matches(target.status) {
            filter = .all
        }
        selectedSessionID = id
    }

    public func selectAdjacentSession(offset: Int) {
        let list = filteredSessions
        guard !list.isEmpty else { return }
        guard let currentID = selectedSession?.id,
              let idx = list.firstIndex(where: { $0.id == currentID }) else {
            selectedSessionID = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, idx + offset))
        selectedSessionID = list[next].id
    }

    public func toggleTheme() {
        themeMode = (themeMode == .light) ? .dark : .light
    }

    public func stepZoom(up: Bool) {
        let all = TextZoomScale.allCases
        guard let idx = all.firstIndex(of: textZoom) else { return }
        let next = up ? min(all.count - 1, idx + 1) : max(0, idx - 1)
        textZoom = all[next]
    }

    public func cycleZoom() {
        let all = TextZoomScale.allCases
        guard let idx = all.firstIndex(of: textZoom) else { return }
        textZoom = all[(idx + 1) % all.count]
    }

    public func resetZoom() {
        textZoom = .pct100
    }

    public func toggleGlobalTouchBar() {
        let target = !isGlobalTouchBarPinned
        isGlobalTouchBarPinned = target
        onPinToggleRequested?(target)
        statusBannerMessage = target
            ? "Pinned to left Touch Bar."
            : "Touch Bar yielded to active app."
    }

    public func syncPinStateFromTouchBar(_ pinned: Bool) {
        if isGlobalTouchBarPinned != pinned {
            isGlobalTouchBarPinned = pinned
        }
    }

    public func goToTerminal(for session: AgentSession) {
        statusBannerMessage = TerminalFocuser.goToTerminal(for: session)
    }

    public func revealWorkspace(for session: AgentSession) {
        if TerminalFocuser.revealWorkspace(session.workspacePath) {
            statusBannerMessage = "Opened \(session.workspaceDisplayPath) in Finder."
        } else {
            errorBannerMessage = "Workspace folder is unavailable on disk."
        }
    }

    public func revealTranscript(for session: AgentSession) {
        if TerminalFocuser.revealTranscript(session.transcriptPath) {
            statusBannerMessage = "Revealed session transcript in Finder."
        } else {
            errorBannerMessage = "Session transcript file could not be found."
        }
    }

    public func dismissSession(_ session: AgentSession) {
        do {
            try coordinator.eventStore.dismissSession(id: session.id)
            statusBannerMessage = "Dismissed \(session.effectiveTitle)."
            refreshNow()
        } catch {
            errorBannerMessage = "Could not dismiss session: \(error.localizedDescription)"
        }
    }

    public func clearCompleted() {
        do {
            let count = try coordinator.eventStore.clearCompletedSessions(currentSessions: sessions)
            statusBannerMessage = count > 0
                ? "Dismissed \(count) completed session\(count == 1 ? "" : "s")."
                : "No completed sessions to dismiss."
            refreshNow()
        } catch {
            errorBannerMessage = "Could not clear completed sessions: \(error.localizedDescription)"
        }
    }

    public func loadSimulatedSessions() {
        do {
            try coordinator.eventStore.seedSimulatedSessions()
            filter = .all
            statusBannerMessage = "Loaded 3 [SIMULATED] sessions."
            refreshNow()
        } catch {
            errorBannerMessage = "Could not create simulated sessions: \(error.localizedDescription)"
        }
    }

    public func clearSimulatedSessions() {
        do {
            let count = try coordinator.eventStore.clearSimulatedSessions()
            statusBannerMessage = "Removed \(count) [SIMULATED] session\(count == 1 ? "" : "s")."
            refreshNow()
        } catch {
            errorBannerMessage = "Could not remove simulated sessions: \(error.localizedDescription)"
        }
    }

    public func refreshHookStatuses() {
        hookStatuses = hookInstaller.inspectAll()
    }

    public func installHook(for target: HookTarget) {
        do {
            try hookInstaller.install(target: target)
            hookStatuses = hookInstaller.inspectAll()
            statusBannerMessage = "\(target.displayName) hook installed."
        } catch {
            errorBannerMessage = "Failed to install \(target.displayName) hooks: \(error.localizedDescription)"
            hookStatuses = hookInstaller.inspectAll()
        }
    }

    public func uninstallHook(for target: HookTarget) {
        do {
            try hookInstaller.uninstall(target: target)
            hookStatuses = hookInstaller.inspectAll()
            statusBannerMessage = "\(target.displayName) hook removed."
        } catch {
            errorBannerMessage = "Failed to remove \(target.displayName) hooks: \(error.localizedDescription)"
            hookStatuses = hookInstaller.inspectAll()
        }
    }

    public func toggleLaunchAtLogin() {
        setLaunchAtLogin(!isLaunchAtLoginEnabled)
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLogin.setEnabled(enabled)
            isLaunchAtLoginEnabled = launchAtLogin.isEnabled
            statusBannerMessage = isLaunchAtLoginEnabled
                ? "AgentSpace will launch and attach to the Touch Bar automatically at login."
                : "Disabled Launch at Login."
        } catch {
            isLaunchAtLoginEnabled = launchAtLogin.isEnabled
            errorBannerMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    private func rescheduleFallbackTimer() {
        // Primary updates come from macOS FSEvents. Keep a fast 3s reconcile while any
        // agent is actively running so process exits / Ctrl+C update promptly, and relax to 30s when idle.
        let hasActiveWork = sessions.contains { $0.status == .inProgress || $0.status == .needsInput }
        let desiredInterval: TimeInterval = hasActiveWork ? 3.0 : 30.0
        guard currentReconcileInterval != desiredInterval else { return }

        currentReconcileInterval = desiredInterval
        reconcileTimer?.invalidate()
        reconcileTimer = Timer.scheduledTimer(withTimeInterval: desiredInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow(userInitiated: false, includeProcessScan: true)
            }
        }
        reconcileTimer?.tolerance = min(0.5, desiredInterval * 0.15)
    }

    private func scheduleDebouncedRefresh() {
        debounceWorkItem?.cancel()
        let now = Date()
        // Leading-friendly throttle: react within 50ms when idle, or coalesce bursts at 110ms.
        let delay: TimeInterval = now.timeIntervalSince(lastDebouncedDispatchAt) > 0.20 ? 0.05 : 0.11
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.lastDebouncedDispatchAt = Date()
                // Reuse short-TTL cached process table during rapid transcript/hook write bursts.
                self.refreshNow(userInitiated: false, includeProcessScan: false)
            }
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setupFileSystemWatcher() {
        fsWatcher?.stop()

        let fm = FileManager.default
        let homePath = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        var candidates: [String] = [coordinator.eventStore.sessionsDirectory.standardizedFileURL.path]

        for dir in coordinator.transcriptParsers.watchDirectories {
            var cursor = dir.standardizedFileURL
            while cursor.path != homePath && cursor.path != "/" {
                if fm.fileExists(atPath: cursor.path) {
                    candidates.append(cursor.path)
                    break
                }
                cursor = cursor.deletingLastPathComponent()
            }
        }

        let uniquePaths = Array(Set(candidates)).sorted()
        guard !uniquePaths.isEmpty else { return }

        let watcher = RecursiveDirectoryWatcher(paths: uniquePaths, latency: 0.08) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedRefresh()
            }
        }
        watcher.start()
        self.fsWatcher = watcher
    }
}

private final class RecursiveDirectoryWatcher: @unchecked Sendable {
    private let paths: [String]
    private let latency: CFTimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.hoga.agentspace.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?

    init(paths: [String], latency: CFTimeInterval, onChange: @escaping @Sendable () -> Void) {
        self.paths = paths
        self.latency = latency
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() {
        guard stream == nil, !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
            guard let info = info, numEvents > 0 else { return }
            let watcher = Unmanaged<RecursiveDirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let count = CFArrayGetCount(cfPaths)
            var relevant = false
            for idx in 0..<count {
                guard let rawPtr = CFArrayGetValueAtIndex(cfPaths, idx) else { continue }
                let path = Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
                let flags = eventFlags[idx]
                let isDir = (flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)) != 0
                if path.hasSuffix(".jsonl") || path.hasSuffix(".json") || (isDir && (path.contains("/sessions") || path.contains("/brain") || path.contains("/projects"))) {
                    relevant = true
                    break
                }
            }
            if relevant {
                watcher.onChange()
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        self.stream = created
    }

    func stop() {
        guard let active = stream else { return }
        FSEventStreamStop(active)
        FSEventStreamInvalidate(active)
        FSEventStreamRelease(active)
        stream = nil
    }
}
