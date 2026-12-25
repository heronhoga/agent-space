import Foundation

public final class AgentCoordinator: @unchecked Sendable {
    public let eventStore: AgentEventStore
    public let transcriptParsers: TranscriptParsers
    public let processScanner: ProcessScanner

    private let procCacheLock = NSLock()
    private var cachedLiveProcs: [LiveAgentProcess] = []
    private var lastProcScanAt: Date = .distantPast
    private var rememberedTerminalApps: [String: String] = [:]
    private let processCacheTTL: TimeInterval = 10.0

    public init(
        eventStore: AgentEventStore = AgentEventStore(),
        transcriptParsers: TranscriptParsers = TranscriptParsers(),
        processScanner: ProcessScanner = ProcessScanner()
    ) {
        self.eventStore = eventStore
        self.transcriptParsers = transcriptParsers
        self.processScanner = processScanner
    }

    public func discoverNow(includeProcessScan: Bool = true) -> DiscoverySnapshot {
        var warnings: [String] = []

        let stored = eventStore.loadSessions()
        warnings.append(contentsOf: stored.warnings)

        let transcripts = transcriptParsers.scanAll()
        warnings.append(contentsOf: transcripts.warnings)

        let liveProcs = resolveLiveProcesses(forceRefresh: includeProcessScan)
        let dismissed = eventStore.loadDismissedMap()

        var byID: [String: AgentSession] = [:]

        for ts in transcripts.sessions {
            byID[ts.id] = ts
        }

        // Hook and CLI sessions override or enrich transcript sessions with matching IDs.
        for explicit in stored.sessions {
            if let existing = byID[explicit.id] {
                byID[explicit.id] = merge(explicit: explicit, transcript: existing)
            } else {
                byID[explicit.id] = explicit
            }
        }

        // Attach live process PID, TTY, and terminal app to matching sessions, or add standalone process sessions.
        var unmatchedProcs: [LiveAgentProcess] = []
        for proc in liveProcs {
            if let matchKey = findMatchingSessionKey(for: proc, in: byID) {
                var s = byID[matchKey]!
                s.pid = proc.pid
                s.tty = s.tty ?? proc.tty
                s.terminalApp = s.terminalApp ?? proc.terminalApp
                if s.workspacePath == nil {
                    s.workspacePath = proc.cwd
                }
                // If a transcript looked idle because no step landed recently, keep it active when CPU is hot.
                if s.status == .completed && proc.cpuPercent >= 2.0 {
                    s.status = .inProgress
                    s.statusReason = "Process actively executing (\(String(format: "%.1f%%", proc.cpuPercent)) CPU)"
                }
                byID[matchKey] = s
            } else {
                unmatchedProcs.append(proc)
            }
        }

        let now = Date()
        for proc in unmatchedProcs {
            let status: AgentRunStatus
            let reason: String
            if proc.cpuPercent >= 1.5 {
                status = .inProgress
                reason = "Active CLI process (\(String(format: "%.1f%%", proc.cpuPercent)) CPU)"
            } else if proc.stateFlags.contains("+") && proc.tty != nil {
                status = .needsInput
                reason = "Waiting on interactive terminal input"
            } else {
                status = .inProgress
                reason = "Running background agent process"
            }

            let session = AgentSession(
                id: "proc-\(proc.provider.identifier)-\(proc.pid)",
                provider: proc.provider,
                title: HookPayloadParser.workspaceTitle(from: proc.cwd, fallback: proc.provider.displayName),
                status: status,
                statusReason: reason,
                taskPrompt: HookPayloadParser.singleLinePreview(proc.commandLine, limit: 180),
                currentStep: proc.tty.map { "Attached to /dev/\($0)" } ?? "PID \(proc.pid)",
                workspacePath: proc.cwd,
                pid: proc.pid,
                tty: proc.tty,
                terminalApp: proc.terminalApp,
                source: .process,
                startedAt: now,
                updatedAt: now,
                isSimulated: false,
                recentEvents: [
                    AgentActivityEvent(timestamp: now, kind: "Status", summary: "Detected running process PID \(proc.pid)")
                ]
            )
            byID[session.id] = session
        }

        let filtered = byID.values.compactMap { rawSession -> AgentSession? in
            if let dismissedAt = dismissed[rawSession.id] {
                // Re-surface a previously dismissed session if new activity arrived after dismissal.
                guard rawSession.updatedAt > dismissedAt.addingTimeInterval(2) else {
                    return nil
                }
            }
            var session = rawSession
            if let term = session.terminalApp {
                procCacheLock.lock()
                rememberedTerminalApps[session.id] = term
                procCacheLock.unlock()
            } else {
                procCacheLock.lock()
                let remembered = rememberedTerminalApps[session.id]
                procCacheLock.unlock()
                session.terminalApp = remembered
            }
            if session.gitBranch == nil, let ws = session.workspacePath {
                session.gitBranch = GitBranchResolver.branch(forWorkspace: ws)
            }
            return session
        }

        let sorted = filtered.sorted { lhs, rhs in
            if lhs.status.sortPriority != rhs.status.sortPriority {
                return lhs.status.sortPriority < rhs.status.sortPriority
            }
            return lhs.updatedAt > rhs.updatedAt
        }

        return DiscoverySnapshot(sessions: sorted, warnings: warnings, lastScanAt: now)
    }

    private func resolveLiveProcesses(forceRefresh: Bool) -> [LiveAgentProcess] {
        let now = Date()
        procCacheLock.lock()
        let isFresh = !forceRefresh && now.timeIntervalSince(lastProcScanAt) < processCacheTTL
        let snapshot = cachedLiveProcs
        procCacheLock.unlock()

        if isFresh {
            return snapshot
        }

        let scanned = processScanner.scanRunningProcesses()
        procCacheLock.lock()
        cachedLiveProcs = scanned
        lastProcScanAt = now
        procCacheLock.unlock()
        return scanned
    }

    private func merge(explicit: AgentSession, transcript: AgentSession) -> AgentSession {
        let preferExplicitStatus = explicit.updatedAt >= transcript.updatedAt.addingTimeInterval(-5)
        var merged = explicit
        if !preferExplicitStatus {
            merged.status = transcript.status
            merged.statusReason = transcript.statusReason
            merged.currentStep = transcript.currentStep ?? explicit.currentStep
            merged.updatedAt = transcript.updatedAt
        }
        if merged.workspacePath == nil { merged.workspacePath = transcript.workspacePath }
        if merged.gitBranch == nil { merged.gitBranch = transcript.gitBranch }
        if merged.transcriptPath == nil { merged.transcriptPath = transcript.transcriptPath }
        if merged.modelName == nil { merged.modelName = transcript.modelName }
        if merged.taskPrompt.count < transcript.taskPrompt.count {
            merged.taskPrompt = transcript.taskPrompt
        }
        if merged.recentEvents.count < transcript.recentEvents.count {
            merged.recentEvents = transcript.recentEvents
        }
        merged.startedAt = min(explicit.startedAt, transcript.startedAt)
        return merged
    }

    private func findMatchingSessionKey(for proc: LiveAgentProcess, in map: [String: AgentSession]) -> String? {
        if let direct = map.first(where: { $0.value.pid == proc.pid }) {
            return direct.key
        }
        guard let cwd = proc.cwd else { return nil }
        let candidates = map.filter { _, session in
            session.provider == proc.provider && session.workspacePath == cwd && !session.isSimulated
        }
        return candidates.max(by: { $0.value.updatedAt < $1.value.updatedAt })?.key
    }
}
