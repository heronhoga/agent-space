import Foundation

public final class AgentCoordinator: @unchecked Sendable {
    public let eventStore: AgentEventStore
    public let transcriptParsers: TranscriptParsers
    public let processScanner: ProcessScanner
    private let processProvider: (@Sendable () -> [LiveAgentProcess])?

    private let procCacheLock = NSLock()
    private var cachedLiveProcs: [LiveAgentProcess] = []
    private var cachedProcScanSucceeded: Bool = false
    private var lastProcScanAt: Date = .distantPast
    private var rememberedTerminalApps: [String: String] = [:]
    private var rememberedSessionForPID: [Int32: String] = [:]
    private let processCacheTTL: TimeInterval = 10.0

    public init(
        eventStore: AgentEventStore = AgentEventStore(),
        transcriptParsers: TranscriptParsers = TranscriptParsers(),
        processScanner: ProcessScanner = ProcessScanner(),
        processProvider: (@Sendable () -> [LiveAgentProcess])? = nil
    ) {
        self.eventStore = eventStore
        self.transcriptParsers = transcriptParsers
        self.processScanner = processScanner
        self.processProvider = processProvider
    }

    public func discoverNow(includeProcessScan: Bool = true) -> DiscoverySnapshot {
        var warnings: [String] = []

        let stored = eventStore.loadSessions()
        warnings.append(contentsOf: stored.warnings)

        let transcripts = transcriptParsers.scanAll()
        warnings.append(contentsOf: transcripts.warnings)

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

        let now = Date()
        var procResult = resolveLiveProcesses(forceRefresh: includeProcessScan)

        // Pair live processes 1-to-1 with matching sessions across multiple tiers so 1 terminal
        // never splits into both a transcript session and a duplicate standalone process session.
        var workingMap = byID
        var unmatchedProcs = attachLiveProcesses(procResult.processes, to: &workingMap, now: now)

        // If we reused a cached process list and an active CLI transcript has no live process,
        // run one fresh process scan before deciding whether that transcript is orphaned/exited.
        if !includeProcessScan && processProvider == nil {
            let hasUnmatchedActiveCLI = workingMap.values.contains { session in
                Self.isUnmatchedActiveCLITranscript(session)
            }
            if hasUnmatchedActiveCLI {
                procResult = resolveLiveProcesses(forceRefresh: true)
                workingMap = byID
                unmatchedProcs = attachLiveProcesses(procResult.processes, to: &workingMap, now: now)
            }
        }

        byID = workingMap

        // When the OS process scan succeeded, any CLI transcript still marked active/needsInput
        // with no live process backing it (e.g. Ctrl+C'd / exited terminal, `/new` replacement,
        // or subagent log) cannot be actively running — mark it ended so 1 terminal never shows
        // 2 running agents.
        if procResult.succeeded {
            for (key, var session) in byID where Self.isUnmatchedActiveCLITranscript(session) {
                session.status = .completed
                session.statusReason = "Session ended (no active process)"
                byID[key] = session
            }
        }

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

    private func resolveLiveProcesses(forceRefresh: Bool) -> (processes: [LiveAgentProcess], succeeded: Bool) {
        if let provider = processProvider {
            return (ProcessScanner.deduplicateProcesses(provider()), true)
        }

        let now = Date()
        procCacheLock.lock()
        let isFresh = !forceRefresh && now.timeIntervalSince(lastProcScanAt) < processCacheTTL
        let snapshot = cachedLiveProcs
        let prevSucceeded = cachedProcScanSucceeded
        procCacheLock.unlock()

        if isFresh {
            return (snapshot, prevSucceeded)
        }

        let scanned = processScanner.scanRunningProcessesWithStatus()
        procCacheLock.lock()
        cachedLiveProcs = scanned.processes
        cachedProcScanSucceeded = scanned.succeeded
        lastProcScanAt = now
        procCacheLock.unlock()
        return scanned
    }

    private static func isUnmatchedActiveCLITranscript(_ session: AgentSession) -> Bool {
        guard session.source == .transcript,
              !session.isSimulated,
              session.pid == nil,
              isActive(session.status) else {
            return false
        }
        switch session.provider {
        case .claude, .openai:
            return true
        case .antigravity:
            // Only apply to CLI transcripts (`antigravity-cli`); leave Antigravity IDE transcripts untouched.
            return session.transcriptPath?.contains("/antigravity-cli/") == true
        default:
            return false
        }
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

    private func attachLiveProcesses(
        _ liveProcs: [LiveAgentProcess],
        to byID: inout [String: AgentSession],
        now: Date
    ) -> [LiveAgentProcess] {
        guard !liveProcs.isEmpty else { return [] }

        procCacheLock.lock()
        let rememberedMap = rememberedSessionForPID
        procCacheLock.unlock()

        var claimedSessions: Set<String> = []
        var matchedProcIndices: Set<Int> = []
        var newPIDBindings: [Int32: String] = [:]

        var normalizedSessionPaths: [String: String] = [:]
        for (key, session) in byID {
            if let norm = Self.normalizePath(session.workspacePath) {
                normalizedSessionPaths[key] = norm
            }
        }
        let normalizedProcPaths: [String?] = liveProcs.map { Self.normalizePath($0.cwd) }

        func bind(procIndex: Int, sessionKey: String) {
            let proc = liveProcs[procIndex]
            guard var s = byID[sessionKey] else { return }
            s.pid = proc.pid
            s.tty = proc.tty ?? s.tty
            s.terminalApp = proc.terminalApp ?? s.terminalApp

            if let procCwd = proc.cwd, !procCwd.isEmpty {
                if s.workspacePath == nil {
                    s.workspacePath = procCwd
                    s.title = HookPayloadParser.workspaceTitle(from: procCwd, fallback: s.title)
                } else if s.source == .transcript,
                          s.provider == .antigravity,
                          let normProc = normalizedProcPaths[procIndex],
                          let normSess = normalizedSessionPaths[sessionKey],
                          Self.isSubpath(normProc, of: normSess) {
                    // Refine an inferred parent directory (e.g. ~/Documents/projects) to the
                    // live process's actual working directory (e.g. ~/Documents/projects/my-app).
                    s.workspacePath = procCwd
                    s.title = HookPayloadParser.workspaceTitle(from: procCwd, fallback: s.title)
                }
            }

            // Only keep a very recently updated completed transcript active on high CPU
            // (never resurrect an older finished conversation into a second running agent).
            if s.status == .completed && proc.cpuPercent >= 2.0 && now.timeIntervalSince(s.updatedAt) < 90 {
                s.status = .inProgress
                s.statusReason = "Process actively executing (\(String(format: "%.1f%%", proc.cpuPercent)) CPU)"
            }

            byID[sessionKey] = s
            claimedSessions.insert(sessionKey)
            matchedProcIndices.insert(procIndex)
            newPIDBindings[proc.pid] = sessionKey
        }

        // Phase A: Pair ALL active sessions (inProgress / needsInput) across every tier FIRST
        // so an old completed session in the same workspace can never steal a live PID from a
        // brand-new active conversation whose workspace is still nil or inferred as a parent dir.

        // Active Tier 1: Direct PID match or explicit session ID hint (active sessions).
        for idx in liveProcs.indices {
            let proc = liveProcs[idx]
            if let hint = proc.sessionIDHint,
               !claimedSessions.contains(hint),
               let session = byID[hint],
               !session.isSimulated,
               Self.isActive(session.status) {
                bind(procIndex: idx, sessionKey: hint)
                continue
            }
            if let direct = byID.first(where: { key, session in
                !claimedSessions.contains(key)
                    && !session.isSimulated
                    && Self.isActive(session.status)
                    && session.pid == proc.pid
            }) {
                bind(procIndex: idx, sessionKey: direct.key)
            }
        }

        // Active Tier 2: Exact normalized workspace path match (same provider, active sessions).
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }
            let rememberedKey = rememberedMap[proc.pid]

            let candidates = byID.filter { key, session in
                !claimedSessions.contains(key)
                    && !session.isSimulated
                    && Self.isActive(session.status)
                    && session.provider == proc.provider
                    && normalizedSessionPaths[key] == procPath
            }

            if let best = candidates.max(by: { lhs, rhs in
                let lhsRem = (lhs.key == rememberedKey)
                let rhsRem = (rhs.key == rememberedKey)
                if lhsRem != rhsRem { return !lhsRem && rhsRem }
                return lhs.value.updatedAt < rhs.value.updatedAt
            }) {
                bind(procIndex: idx, sessionKey: best.key)
            }
        }

        // Active Tier 3: Ancestor / descendant workspace path match (same provider, active sessions).
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }
            let rememberedKey = rememberedMap[proc.pid]

            let candidates = byID.filter { key, session in
                guard !claimedSessions.contains(key),
                      !session.isSimulated,
                      Self.isActive(session.status),
                      session.provider == proc.provider,
                      let sessPath = normalizedSessionPaths[key] else {
                    return false
                }
                return Self.isSubpath(procPath, of: sessPath) || Self.isSubpath(sessPath, of: procPath)
            }

            if let best = candidates.max(by: { lhs, rhs in
                let lhsDepth = Self.commonPathDepth(procPath, normalizedSessionPaths[lhs.key] ?? "")
                let rhsDepth = Self.commonPathDepth(procPath, normalizedSessionPaths[rhs.key] ?? "")
                if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
                let lhsRem = (lhs.key == rememberedKey)
                let rhsRem = (rhs.key == rememberedKey)
                if lhsRem != rhsRem { return !lhsRem && rhsRem }
                return lhs.value.updatedAt < rhs.value.updatedAt
            }) {
                bind(procIndex: idx, sessionKey: best.key)
            }
        }

        // Active Tier 4: Remembered PID -> active session binding.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            if let rememberedKey = rememberedMap[proc.pid],
               !claimedSessions.contains(rememberedKey),
               let session = byID[rememberedKey],
               !session.isSimulated,
               Self.isActive(session.status),
               session.provider == proc.provider {
                bind(procIndex: idx, sessionKey: rememberedKey)
            }
        }

        // Active Tier 5: Unclaimed active session fallback for sessions without an explicit cwd
        // (e.g. brand-new transcripts with nil workspace, or Antigravity CLI transcripts whose
        // inferred workspace pointed at a sibling repo read earlier in the turn).
        struct PairCandidate {
            let procIndex: Int
            let sessionKey: String
            let sameParentBonus: Int
            let sharedDepth: Int
            let cpu: Double
            let updatedAt: Date
        }

        var fallbackPairs: [PairCandidate] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            let procPath = normalizedProcPaths[idx]

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      !session.isSimulated,
                      session.pid == nil,
                      session.provider == proc.provider,
                      Self.isActive(session.status),
                      now.timeIntervalSince(session.updatedAt) < 900 else {
                    continue
                }

                let isAntigravityCLI = session.provider == .antigravity
                    && session.source == .transcript
                    && (session.transcriptPath?.contains("/antigravity-ide/") != true)
                let eligible = (session.workspacePath == nil) || isAntigravityCLI
                guard eligible else { continue }

                let sessPath = normalizedSessionPaths[key]
                let depth = (procPath != nil && sessPath != nil)
                    ? Self.commonPathDepth(procPath!, sessPath!)
                    : 0
                let sameParent = depth >= 3 ? 1 : 0

                fallbackPairs.append(PairCandidate(
                    procIndex: idx,
                    sessionKey: key,
                    sameParentBonus: sameParent,
                    sharedDepth: depth,
                    cpu: proc.cpuPercent,
                    updatedAt: session.updatedAt
                ))
            }
        }

        fallbackPairs.sort { lhs, rhs in
            if lhs.sameParentBonus != rhs.sameParentBonus { return lhs.sameParentBonus > rhs.sameParentBonus }
            if lhs.sharedDepth != rhs.sharedDepth { return lhs.sharedDepth > rhs.sharedDepth }
            if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
            return lhs.updatedAt > rhs.updatedAt
        }

        for pair in fallbackPairs {
            guard !matchedProcIndices.contains(pair.procIndex),
                  !claimedSessions.contains(pair.sessionKey) else {
                continue
            }
            bind(procIndex: pair.procIndex, sessionKey: pair.sessionKey)
        }

        // Phase B: Pair any remaining idle processes with completed/error sessions (for Go to Terminal / TTY metadata).

        // Inactive Tier 6a: Direct PID match or explicit session ID hint.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            if let hint = proc.sessionIDHint,
               !claimedSessions.contains(hint),
               let session = byID[hint],
               !session.isSimulated {
                bind(procIndex: idx, sessionKey: hint)
                continue
            }
            if let direct = byID.first(where: { key, session in
                !claimedSessions.contains(key) && !session.isSimulated && session.pid == proc.pid
            }) {
                bind(procIndex: idx, sessionKey: direct.key)
            }
        }

        // Inactive Tier 6b: Exact normalized workspace path match.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }
            let rememberedKey = rememberedMap[proc.pid]

            let candidates = byID.filter { key, session in
                !claimedSessions.contains(key)
                    && !session.isSimulated
                    && session.provider == proc.provider
                    && normalizedSessionPaths[key] == procPath
            }

            if let best = candidates.max(by: { lhs, rhs in
                let lhsRem = (lhs.key == rememberedKey)
                let rhsRem = (rhs.key == rememberedKey)
                if lhsRem != rhsRem { return !lhsRem && rhsRem }
                return lhs.value.updatedAt < rhs.value.updatedAt
            }) {
                bind(procIndex: idx, sessionKey: best.key)
            }
        }

        // Inactive Tier 6c: Recent ancestor/descendant workspace path match or remembered PID binding.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            if let procPath = normalizedProcPaths[idx] {
                let candidates = byID.filter { key, session in
                    guard !claimedSessions.contains(key),
                          !session.isSimulated,
                          session.provider == proc.provider,
                          let sessPath = normalizedSessionPaths[key] else {
                        return false
                    }
                    guard Self.isSubpath(procPath, of: sessPath) || Self.isSubpath(sessPath, of: procPath) else {
                        return false
                    }
                    return now.timeIntervalSince(session.updatedAt) < 900
                }
                if let best = candidates.max(by: { $0.value.updatedAt < $1.value.updatedAt }) {
                    bind(procIndex: idx, sessionKey: best.key)
                    continue
                }
            }
            if let rememberedKey = rememberedMap[proc.pid],
               !claimedSessions.contains(rememberedKey),
               let session = byID[rememberedKey],
               !session.isSimulated,
               session.provider == proc.provider {
                bind(procIndex: idx, sessionKey: rememberedKey)
            }
        }

        // Persist active PID -> session bindings and drop exited PIDs.
        let activePIDs = Set(liveProcs.map { $0.pid })
        procCacheLock.lock()
        var updatedBindings = rememberedSessionForPID.filter { activePIDs.contains($0.key) }
        for (pid, key) in newPIDBindings {
            updatedBindings[pid] = key
        }
        rememberedSessionForPID = updatedBindings
        procCacheLock.unlock()

        return liveProcs.indices
            .filter { !matchedProcIndices.contains($0) }
            .map { liveProcs[$0] }
    }

    private static func isActive(_ status: AgentRunStatus) -> Bool {
        status == .inProgress || status == .needsInput
    }

    private static func normalizePath(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        var url = URL(fileURLWithPath: raw)
        if FileManager.default.fileExists(atPath: url.path) {
            url = url.resolvingSymlinksInPath()
        }
        var normalized = url.standardizedFileURL.path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    private static func isSubpath(_ child: String, of parent: String) -> Bool {
        guard child != parent, !parent.isEmpty else { return false }
        let trivialRoots: Set<String> = ["/", "/Users", "/var", "/private", "/private/var", "/tmp", "/private/tmp"]
        if trivialRoots.contains(parent) { return false }
        let home = normalizePath(FileManager.default.homeDirectoryForCurrentUser.path)
        if parent == home { return false }
        return child.hasPrefix(parent + "/")
    }

    private static func commonPathDepth(_ a: String, _ b: String) -> Int {
        let aParts = a.split(separator: "/")
        let bParts = b.split(separator: "/")
        var depth = 0
        for (x, y) in zip(aParts, bParts) {
            if x == y {
                depth += 1
            } else {
                break
            }
        }
        return depth
    }
}
