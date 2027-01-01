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
    private let processCacheTTL: TimeInterval = 2.5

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
        procCacheLock.lock()
        let previouslyBoundSessionIDs = Set(rememberedSessionForPID.values)
        procCacheLock.unlock()

        var procResult = resolveLiveProcesses(forceRefresh: includeProcessScan)

        func runAttachmentPass(using scan: (processes: [LiveAgentProcess], succeeded: Bool)) -> (
            map: [String: AgentSession],
            unmatched: [LiveAgentProcess],
            deadExplicitPIDKeys: Set<String>
        ) {
            var working = byID
            var deadKeys: Set<String> = []
            if scan.succeeded {
                let livePIDs = Set(scan.processes.map { $0.pid })
                for (key, var session) in working {
                    if let explicitPID = session.pid, !livePIDs.contains(explicitPID) {
                        deadKeys.insert(key)
                        session.pid = nil
                        working[key] = session
                    }
                }
            }
            let unmatched = attachLiveProcesses(scan.processes, to: &working, now: now)
            return (working, unmatched, deadKeys)
        }

        // Pair live processes 1-to-1 with matching sessions across multiple tiers so 1 terminal
        // never splits into both a transcript session and a duplicate standalone process session.
        var pass = runAttachmentPass(using: procResult)

        // If we reused a cached process list and an active CLI session has no live process,
        // run one fresh process scan before deciding whether that session is orphaned/exited.
        if !includeProcessScan && processProvider == nil {
            let hasUnmatchedActiveCLI = pass.map.contains { key, session in
                Self.isUnmatchedActiveCLISession(
                    session,
                    hadDeadExplicitPID: pass.deadExplicitPIDKeys.contains(key),
                    wasPreviouslyBoundToPID: previouslyBoundSessionIDs.contains(key)
                )
            }
            if hasUnmatchedActiveCLI {
                procResult = resolveLiveProcesses(forceRefresh: true)
                pass = runAttachmentPass(using: procResult)
            }
        }

        byID = pass.map
        let unmatchedProcs = pass.unmatched

        // When the OS process scan succeeded, any CLI session still marked active/needsInput
        // with no live process backing it (e.g. Ctrl+C'd / closed terminal, `/new` replacement,
        // or subagent log) cannot be actively running — mark it ended.
        if procResult.succeeded {
            for (key, var session) in byID where Self.isUnmatchedActiveCLISession(
                session,
                hadDeadExplicitPID: pass.deadExplicitPIDKeys.contains(key),
                wasPreviouslyBoundToPID: previouslyBoundSessionIDs.contains(key)
            ) {
                session.status = .completed
                session.statusReason = "Session ended (no active process)"
                byID[key] = session
                if session.source == .hook {
                    try? eventStore.saveSession(session)
                }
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

        var filtered = byID.values.compactMap { rawSession -> AgentSession? in
            if let dismissedAt = dismissed[rawSession.id] {
                // Re-surface a previously dismissed session if new activity arrived after dismissal.
                guard rawSession.updatedAt > dismissedAt.addingTimeInterval(2) else {
                    return nil
                }
            }
            var session = rawSession
            session.sessionIndexInProject = nil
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

        // Assign stable #1, #2, ... project session indices whenever 2+ visible sessions share the same project title.
        var groupsByTitle: [String: [Int]] = [:]
        for idx in filtered.indices {
            let groupKey = "\(filtered[idx].isSimulated ? "sim" : "live"):\(filtered[idx].title.lowercased())"
            groupsByTitle[groupKey, default: []].append(idx)
        }
        for (_, indices) in groupsByTitle where indices.count >= 2 {
            let ordered = indices.sorted { lhs, rhs in
                if filtered[lhs].startedAt != filtered[rhs].startedAt {
                    return filtered[lhs].startedAt < filtered[rhs].startedAt
                }
                return filtered[lhs].id < filtered[rhs].id
            }
            for (rank, sessionIdx) in ordered.enumerated() {
                filtered[sessionIdx].sessionIndexInProject = rank + 1
            }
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

    private static func isUnmatchedActiveCLISession(
        _ session: AgentSession,
        hadDeadExplicitPID: Bool,
        wasPreviouslyBoundToPID: Bool
    ) -> Bool {
        guard !session.isSimulated,
              session.pid == nil,
              isActive(session.status) else {
            return false
        }

        if session.source == .hook {
            return hadDeadExplicitPID || wasPreviouslyBoundToPID
        }

        guard session.source == .transcript else {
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

    private static func isEligibleForCLIProcess(_ session: AgentSession, proc: LiveAgentProcess) -> Bool {
        guard !session.isSimulated, session.provider == proc.provider else {
            return false
        }
        if proc.provider == .antigravity, let tp = session.transcriptPath {
            if tp.contains("/antigravity-ide/") || tp.contains("/.gemini/antigravity/brain/") {
                return false
            }
        }
        return true
    }

    private func merge(explicit: AgentSession, transcript: AgentSession) -> AgentSession {
        let preferExplicitStatus: Bool = {
            if explicit.updatedAt >= transcript.updatedAt {
                return true
            }
            // Only allow a 1-second grace window when the explicit hook is already in a completed/waiting/error
            // state; never let an older inProgress hook mask a newer completed transcript.
            if explicit.status != .inProgress && explicit.updatedAt >= transcript.updatedAt.addingTimeInterval(-1.0) {
                return true
            }
            return false
        }()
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

        let procIndexByPID: [Int32: Int] = Dictionary(
            uniqueKeysWithValues: liveProcs.enumerated().map { ($0.element.pid, $0.offset) }
        )

        // Track which existing sessions already belong to a currently live PID (either via
        // remembered binding or explicit hook PID) so an idle sibling process in the same
        // project never steals an active session away from its actual live process.
        var reservedOwnerForSession: [String: Int32] = [:]
        var pidOwnsExistingSession: Set<Int32> = []
        for (pid, sessKey) in rememberedMap {
            if procIndexByPID[pid] != nil, let sess = byID[sessKey], !sess.isSimulated {
                reservedOwnerForSession[sessKey] = pid
                pidOwnsExistingSession.insert(pid)
            }
        }
        for (sessKey, sess) in byID where !sess.isSimulated {
            if let pid = sess.pid, procIndexByPID[pid] != nil {
                if let prevKey = rememberedMap[pid], prevKey != sessKey,
                   let prevSess = byID[prevKey], Self.isActive(prevSess.status) && !Self.isActive(sess.status) {
                    // Keep active remembered owner over an older completed session sharing the same PID after `/new`.
                } else {
                    reservedOwnerForSession[sessKey] = pid
                }
                pidOwnsExistingSession.insert(pid)
            }
        }

        var normalizedSessionPaths: [String: String] = [:]
        for (key, session) in byID {
            if let norm = Self.normalizePath(session.workspacePath) {
                normalizedSessionPaths[key] = norm
            }
        }
        let normalizedProcPaths: [String?] = liveProcs.map { Self.normalizePath($0.cwd) }

        func isReservedByAnotherUnmatchedProc(sessionKey: String, candidatePID: Int32) -> Bool {
            guard let ownerPID = reservedOwnerForSession[sessionKey],
                  ownerPID != candidatePID,
                  let ownerIdx = procIndexByPID[ownerPID],
                  !matchedProcIndices.contains(ownerIdx) else {
                return false
            }
            return true
        }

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

            // Note: Do NOT override `s.status == .completed` back to `.inProgress` based on
            // `ps` CPU percentage — `ps -o pcpu` is a decayed historical average that stays >= 2%
            // for several seconds after a turn finishes (and would also falsely resurrect a
            // completed sibling session when multiple sessions run in the same project).

            byID[sessionKey] = s
            claimedSessions.insert(sessionKey)
            matchedProcIndices.insert(procIndex)
            newPIDBindings[proc.pid] = sessionKey

            // Ensure no other unclaimed session retains a stale copy of this now-claimed PID.
            for (otherKey, var otherSession) in byID where otherKey != sessionKey && otherSession.pid == proc.pid {
                otherSession.pid = nil
                byID[otherKey] = otherSession
            }
        }

        struct ScoredMatch {
            let procIndex: Int
            let sessionKey: String
            let exactRemembered: Int
            let procIsUnboundNew: Int
            let pathDepth: Int
            let launchedTogether: Int
            let cpu: Double
            let negStartDelta: Double
            let updatedAt: Date

            static func isHigherPriority(_ lhs: ScoredMatch, _ rhs: ScoredMatch) -> Bool {
                if lhs.exactRemembered != rhs.exactRemembered { return lhs.exactRemembered > rhs.exactRemembered }
                if lhs.procIsUnboundNew != rhs.procIsUnboundNew { return lhs.procIsUnboundNew > rhs.procIsUnboundNew }
                if lhs.pathDepth != rhs.pathDepth { return lhs.pathDepth > rhs.pathDepth }
                if lhs.launchedTogether != rhs.launchedTogether { return lhs.launchedTogether > rhs.launchedTogether }
                if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
                if lhs.negStartDelta != rhs.negStartDelta { return lhs.negStartDelta > rhs.negStartDelta }
                return lhs.updatedAt > rhs.updatedAt
            }
        }

        func makeScoredMatch(procIndex: Int, sessionKey: String, session: AgentSession, pathDepth: Int) -> ScoredMatch {
            let proc = liveProcs[procIndex]
            let exactRem = (rememberedMap[proc.pid] == sessionKey || session.pid == proc.pid) ? 1 : 0
            let isUnbound = (exactRem == 1) ? 2 : (pidOwnsExistingSession.contains(proc.pid) ? 0 : 1)
            let startDelta = proc.startedAt.map { abs(session.startedAt.timeIntervalSince($0)) } ?? 999_999
            let launchedTogether = startDelta <= 20.0 ? 1 : 0
            return ScoredMatch(
                procIndex: procIndex,
                sessionKey: sessionKey,
                exactRemembered: exactRem,
                procIsUnboundNew: isUnbound,
                pathDepth: pathDepth,
                launchedTogether: launchedTogether,
                cpu: proc.cpuPercent,
                negStartDelta: -startDelta,
                updatedAt: session.updatedAt
            )
        }

        func applyScoredMatches(_ matches: [ScoredMatch]) {
            guard !matches.isEmpty else { return }
            let sorted = matches.sorted(by: ScoredMatch.isHigherPriority)
            for m in sorted {
                guard !matchedProcIndices.contains(m.procIndex),
                      !claimedSessions.contains(m.sessionKey) else {
                    continue
                }
                bind(procIndex: m.procIndex, sessionKey: m.sessionKey)
            }
        }

        // Phase A: Pair active sessions (inProgress / needsInput) while respecting live PID ownership
        // so two sessions in the same project never steal each other's PID, TTY, or status.

        // Active Tier 1: Direct PID match or explicit session ID hint (active sessions).
        for idx in liveProcs.indices {
            let proc = liveProcs[idx]
            if let hint = proc.sessionIDHint,
               !claimedSessions.contains(hint),
               let session = byID[hint],
               Self.isEligibleForCLIProcess(session, proc: proc),
               Self.isActive(session.status) {
                bind(procIndex: idx, sessionKey: hint)
                continue
            }
            let directCandidates = byID.filter { key, session in
                !claimedSessions.contains(key)
                    && Self.isEligibleForCLIProcess(session, proc: proc)
                    && Self.isActive(session.status)
                    && session.pid == proc.pid
            }
            if let bestDirect = directCandidates.max(by: { $0.value.updatedAt < $1.value.updatedAt }) {
                bind(procIndex: idx, sessionKey: bestDirect.key)
            }
        }

        // Active Tier 2: Exact normalized workspace path match (all-pairs scored across same provider).
        var tier2Matches: [ScoredMatch] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }
            let depth = procPath.split(separator: "/").count

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      Self.isEligibleForCLIProcess(session, proc: proc),
                      Self.isActive(session.status),
                      normalizedSessionPaths[key] == procPath,
                      !isReservedByAnotherUnmatchedProc(sessionKey: key, candidatePID: proc.pid) else {
                    continue
                }
                tier2Matches.append(makeScoredMatch(procIndex: idx, sessionKey: key, session: session, pathDepth: depth))
            }
        }
        applyScoredMatches(tier2Matches)

        // Active Tier 3: Ancestor / descendant workspace path match (all-pairs scored).
        var tier3Matches: [ScoredMatch] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      Self.isEligibleForCLIProcess(session, proc: proc),
                      Self.isActive(session.status),
                      let sessPath = normalizedSessionPaths[key],
                      (Self.isSubpath(procPath, of: sessPath) || Self.isSubpath(sessPath, of: procPath)),
                      !isReservedByAnotherUnmatchedProc(sessionKey: key, candidatePID: proc.pid) else {
                    continue
                }
                let depth = Self.commonPathDepth(procPath, sessPath)
                tier3Matches.append(makeScoredMatch(procIndex: idx, sessionKey: key, session: session, pathDepth: depth))
            }
        }
        applyScoredMatches(tier3Matches)

        // Active Tier 4: Remembered PID -> active session binding.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            if let rememberedKey = rememberedMap[proc.pid],
               !claimedSessions.contains(rememberedKey),
               let session = byID[rememberedKey],
               Self.isEligibleForCLIProcess(session, proc: proc),
               Self.isActive(session.status) {
                bind(procIndex: idx, sessionKey: rememberedKey)
            }
        }

        // Active Tier 5: Unclaimed active session fallback for sessions without an explicit cwd
        // (e.g. brand-new transcripts with nil workspace, or Antigravity CLI transcripts whose
        // inferred workspace pointed at a sibling repo read earlier in the turn).
        var tier5Matches: [ScoredMatch] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            let procPath = normalizedProcPaths[idx]

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      Self.isEligibleForCLIProcess(session, proc: proc),
                      session.pid == nil,
                      Self.isActive(session.status),
                      now.timeIntervalSince(session.updatedAt) < 900,
                      !isReservedByAnotherUnmatchedProc(sessionKey: key, candidatePID: proc.pid) else {
                    continue
                }

                let isAntigravityCLI = session.provider == .antigravity
                    && session.source == .transcript
                let eligible = (session.workspacePath == nil) || isAntigravityCLI
                guard eligible else { continue }

                let sessPath = normalizedSessionPaths[key]
                let depth = (procPath != nil && sessPath != nil)
                    ? Self.commonPathDepth(procPath!, sessPath!)
                    : 0
                tier5Matches.append(makeScoredMatch(procIndex: idx, sessionKey: key, session: session, pathDepth: depth))
            }
        }
        applyScoredMatches(tier5Matches)

        // Phase B: Pair any remaining idle processes with completed/error sessions (for Go to Terminal / TTY metadata).

        // Inactive Tier 6a: Direct PID match, remembered PID match, or explicit session ID hint.
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            if let hint = proc.sessionIDHint,
               !claimedSessions.contains(hint),
               let session = byID[hint],
               Self.isEligibleForCLIProcess(session, proc: proc) {
                bind(procIndex: idx, sessionKey: hint)
                continue
            }
            if let direct = byID.first(where: { key, session in
                !claimedSessions.contains(key)
                    && Self.isEligibleForCLIProcess(session, proc: proc)
                    && session.pid == proc.pid
            }) {
                bind(procIndex: idx, sessionKey: direct.key)
                continue
            }
            if let rememberedKey = rememberedMap[proc.pid],
               !claimedSessions.contains(rememberedKey),
               let session = byID[rememberedKey],
               Self.isEligibleForCLIProcess(session, proc: proc) {
                bind(procIndex: idx, sessionKey: rememberedKey)
            }
        }

        // Inactive Tier 6b: Exact normalized workspace path match (all-pairs scored).
        var tier6bMatches: [ScoredMatch] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }
            let depth = procPath.split(separator: "/").count

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      Self.isEligibleForCLIProcess(session, proc: proc),
                      normalizedSessionPaths[key] == procPath else {
                    continue
                }
                tier6bMatches.append(makeScoredMatch(procIndex: idx, sessionKey: key, session: session, pathDepth: depth))
            }
        }
        applyScoredMatches(tier6bMatches)

        // Inactive Tier 6c: Recent ancestor/descendant workspace path match.
        var tier6cMatches: [ScoredMatch] = []
        for idx in liveProcs.indices where !matchedProcIndices.contains(idx) {
            let proc = liveProcs[idx]
            guard let procPath = normalizedProcPaths[idx] else { continue }

            for (key, session) in byID {
                guard !claimedSessions.contains(key),
                      Self.isEligibleForCLIProcess(session, proc: proc),
                      let sessPath = normalizedSessionPaths[key],
                      (Self.isSubpath(procPath, of: sessPath) || Self.isSubpath(sessPath, of: procPath)),
                      now.timeIntervalSince(session.updatedAt) < 900 else {
                    continue
                }
                let depth = Self.commonPathDepth(procPath, sessPath)
                tier6cMatches.append(makeScoredMatch(procIndex: idx, sessionKey: key, session: session, pathDepth: depth))
            }
        }
        applyScoredMatches(tier6cMatches)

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
