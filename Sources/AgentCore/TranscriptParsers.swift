import Foundation

public final class TranscriptParsers: @unchecked Sendable {
    private let homeDirectory: URL
    private let recencyWindow: TimeInterval

    private struct CachedEntry {
        let mtime: Date
        let fileSize: UInt64
        let session: AgentSession
        let cachedAt: Date
    }

    private let cacheLock = NSLock()
    private var parseCache: [String: CachedEntry] = [:]

    private static let formatterLock = NSLock()
    private static let sharedISOFormatter: ISO8601DateFormatter = {
        ISO8601DateFormatter()
    }()
    private static let rootCacheLock = NSLock()
    private static var projectRootCache: [String: String] = [:]

    private static func parseISO8601(_ string: String) -> Date? {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return sharedISOFormatter.date(from: string)
    }

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        recencyWindow: TimeInterval = 24 * 3600
    ) {
        self.homeDirectory = homeDirectory
        self.recencyWindow = recencyWindow
    }

    private func cachedSession(forPath path: String, mtime: Date, fileSize: UInt64) -> AgentSession? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let entry = parseCache[path],
              entry.mtime == mtime,
              entry.fileSize == fileSize else {
            return nil
        }
        // Completed/error sessions never change state while file mtime & size are unchanged.
        // Active sessions can re-evaluate age thresholds every 10 seconds even if unmodified.
        if entry.session.status == .completed || entry.session.status == .error {
            return entry.session
        }
        if Date().timeIntervalSince(entry.cachedAt) < 10.0 {
            return entry.session
        }
        return nil
    }

    private func storeCachedSession(_ session: AgentSession, forPath path: String, mtime: Date, fileSize: UInt64) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if parseCache.count > 96 {
            let cutoff = Date().addingTimeInterval(-3600)
            parseCache = parseCache.filter { $0.value.cachedAt >= cutoff }
        }
        parseCache[path] = CachedEntry(mtime: mtime, fileSize: fileSize, session: session, cachedAt: Date())
    }

    /// Directories whose subdirectories receive agent transcript JSONL updates.
    public var watchDirectories: [URL] {
        [
            homeDirectory.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true),
            homeDirectory.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true),
            homeDirectory.appendingPathComponent(".gemini/antigravity-ide/brain", isDirectory: true),
            homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true),
            homeDirectory.appendingPathComponent(".codex/sessions", isDirectory: true)
        ]
    }

    public func scanAll() -> (sessions: [AgentSession], warnings: [String]) {
        var allSessions: [AgentSession] = []
        var allWarnings: [String] = []

        let agy = scanAntigravity()
        allSessions.append(contentsOf: agy.sessions)
        allWarnings.append(contentsOf: agy.warnings)

        let claude = scanClaude()
        allSessions.append(contentsOf: claude.sessions)
        allWarnings.append(contentsOf: claude.warnings)

        let codex = scanCodex()
        allSessions.append(contentsOf: codex.sessions)
        allWarnings.append(contentsOf: codex.warnings)

        return (allSessions, allWarnings)
    }

    public func scanAntigravity() -> (sessions: [AgentSession], warnings: [String]) {
        let roots = [
            homeDirectory.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true),
            homeDirectory.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true),
            homeDirectory.appendingPathComponent(".gemini/antigravity-ide/brain", isDirectory: true)
        ]

        var candidates: [(url: URL, convID: String, mtime: Date, fileSize: UInt64)] = []
        var seenIDs: Set<String> = []
        let cutoff = Date().addingTimeInterval(-recencyWindow)

        for root in roots {
            if let dirs = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) {
                for dir in dirs {
                    let convID = dir.lastPathComponent
                    let transcriptURL = dir
                        .appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
                    guard let attrs = try? FileManager.default.attributesOfItem(atPath: transcriptURL.path),
                          let mtime = attrs[.modificationDate] as? Date,
                          mtime >= cutoff else {
                        continue
                    }
                    let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    if seenIDs.insert(convID).inserted {
                        candidates.append((transcriptURL, convID, mtime, fileSize))
                    }
                }
            }

            if let activeID = ProcessInfo.processInfo.environment["ANTIGRAVITY_CONVERSATION_ID"],
               !activeID.isEmpty,
               !seenIDs.contains(activeID) {
                let directURL = root
                    .appendingPathComponent(activeID, isDirectory: true)
                    .appendingPathComponent(".system_generated/logs/transcript.jsonl", isDirectory: false)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: directURL.path),
                   let mtime = attrs[.modificationDate] as? Date {
                    let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    seenIDs.insert(activeID)
                    candidates.append((directURL, activeID, mtime, fileSize))
                }
            }
        }

        candidates.sort { $0.mtime > $1.mtime }
        var sessions: [AgentSession] = []
        var warnings: [String] = []

        for item in candidates.prefix(12) {
            if let cached = cachedSession(forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize) {
                sessions.append(cached)
                continue
            }
            do {
                if let parsed = try Self.parseAntigravityTranscript(
                    url: item.url,
                    conversationID: item.convID,
                    modificationDate: item.mtime
                ) {
                    storeCachedSession(parsed, forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize)
                    sessions.append(parsed)
                }
            } catch {
                warnings.append("Antigravity log \(item.convID.prefix(8)): \(error.localizedDescription)")
            }
        }
        return (sessions, warnings)
    }

    public static func parseAntigravityTranscript(
        url: URL,
        conversationID: String,
        modificationDate: Date
    ) throws -> AgentSession? {
        let lines = try readHeadAndTailLines(url: url, headBytes: 32_768, tailBytes: 131_072)
        guard !lines.isEmpty else { return nil }

        var startedAt: Date = modificationDate
        var primaryPrompt: String = ""
        var modelName: String?
        var inferredWorkspace: String?
        var events: [AgentActivityEvent] = []

        struct PlannerSnapshot {
            var stepIndex: Int
            var content: String?
            var toolCalls: [(name: String, summary: String)]
            var hasAskQuestion: Bool
            var askQuestionPrompt: String?
        }

        var lastPlanner: PlannerSnapshot?
        var genericCountAfterPlanner = 0
        var lastStepType = ""
        var lastStepStatus = ""
        var lastErrorText: String?

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let stepIndex = (obj["step_index"] as? Int) ?? 0
            let type = (obj["type"] as? String) ?? ""
            let status = (obj["status"] as? String) ?? ""
            let stepDate = (obj["created_at"] as? String).flatMap { Self.parseISO8601($0) } ?? modificationDate
            if stepIndex == 0 {
                startedAt = stepDate
            }

            lastStepType = type
            lastStepStatus = status

            if type == "USER_INPUT", let content = obj["content"] as? String {
                if content.contains("<USER_REQUEST>") {
                    let cleaned = HookPayloadParser.cleanUserPrompt(content)
                    if !cleaned.isEmpty {
                        if primaryPrompt.isEmpty || cleaned.count > 12 {
                            primaryPrompt = cleaned
                        }
                        appendEvent(&events, at: stepDate, kind: "Prompt", summary: HookPayloadParser.singleLinePreview(cleaned))
                    }
                }
            } else if type == "PLANNER_RESPONSE" {
                if let m = obj["model"] as? String, !m.isEmpty {
                    modelName = m
                }
                let content = obj["content"] as? String
                var parsedTools: [(name: String, summary: String)] = []
                var hasAsk = false
                var askText: String?

                if let rawCalls = obj["tool_calls"] as? [[String: Any]] {
                    for call in rawCalls {
                        let name = (call["name"] as? String) ?? "tool"
                        let args = call["args"] as? [String: Any]
                        if inferredWorkspace == nil, let ws = extractWorkspace(fromTool: name, args: args) {
                            inferredWorkspace = ws
                        }
                        let summary = extractAntigravityToolSummary(name: name, args: args)
                        parsedTools.append((name, summary))
                        if name == "ask_question" {
                            hasAsk = true
                            askText = summary
                            appendEvent(&events, at: stepDate, kind: "Question", summary: summary)
                        } else {
                            appendEvent(&events, at: stepDate, kind: "Tool", summary: summary)
                        }
                    }
                }

                if parsedTools.isEmpty, let text = content, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    appendEvent(&events, at: stepDate, kind: "Reply", summary: HookPayloadParser.singleLinePreview(text))
                }

                lastPlanner = PlannerSnapshot(
                    stepIndex: stepIndex,
                    content: content,
                    toolCalls: parsedTools,
                    hasAskQuestion: hasAsk,
                    askQuestionPrompt: askText
                )
                genericCountAfterPlanner = 0
            } else if type == "GENERIC" {
                if lastPlanner != nil {
                    genericCountAfterPlanner += 1
                }
                if status == "ERROR", let err = obj["error"] as? String, !err.isEmpty {
                    lastErrorText = err
                }
            }
        }

        if primaryPrompt.isEmpty {
            primaryPrompt = "Antigravity conversation \(conversationID.prefix(8))"
        }

        let age = Date().timeIntervalSince(modificationDate)
        var runStatus: AgentRunStatus = .completed
        var statusReason = "Turn completed"
        var currentStep: String?

        if let planner = lastPlanner {
            let totalTools = planner.toolCalls.count
            if totalTools > 0 && genericCountAfterPlanner < totalTools {
                if planner.hasAskQuestion {
                    runStatus = .needsInput
                    statusReason = "Waiting for user answer"
                    currentStep = planner.askQuestionPrompt ?? "Waiting for user input"
                } else if age < 600 {
                    runStatus = .inProgress
                    let idx = min(genericCountAfterPlanner, totalTools - 1)
                    let activeTool = planner.toolCalls[idx]
                    statusReason = "Running \(activeTool.name)"
                    currentStep = activeTool.summary
                } else {
                    runStatus = .completed
                    statusReason = "Session idle"
                    currentStep = planner.toolCalls.last?.summary
                }
            } else if totalTools > 0 && genericCountAfterPlanner >= totalTools {
                if age < 180 {
                    runStatus = .inProgress
                    statusReason = "Generating next step"
                    currentStep = planner.toolCalls.last?.summary
                } else {
                    runStatus = .completed
                    statusReason = "Session idle"
                    currentStep = planner.toolCalls.last?.summary
                }
            } else {
                let trimmed = (planner.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let lastLine = trimmed.split(separator: "\n").last.map(String.init) ?? trimmed
                if lastLine.hasSuffix("?") && age < 2700 {
                    runStatus = .needsInput
                    statusReason = "Waiting for user reply"
                    currentStep = HookPayloadParser.singleLinePreview(lastLine)
                } else {
                    runStatus = .completed
                    statusReason = "Turn completed"
                    if !trimmed.isEmpty {
                        currentStep = HookPayloadParser.singleLinePreview(trimmed)
                    }
                }
            }
        } else if lastStepType == "USER_INPUT" && age < 180 {
            runStatus = .inProgress
            statusReason = "Processing user prompt"
            currentStep = HookPayloadParser.singleLinePreview(primaryPrompt)
        } else if lastStepStatus == "ERROR", let err = lastErrorText {
            runStatus = .error
            statusReason = "Step failed"
            currentStep = err
        }

        let title = HookPayloadParser.workspaceTitle(
            from: inferredWorkspace,
            fallback: "agy-\(conversationID.prefix(6))"
        )

        return AgentSession(
            id: "agy-\(conversationID)",
            provider: .antigravity,
            title: title,
            modelName: modelName,
            status: runStatus,
            statusReason: statusReason,
            taskPrompt: primaryPrompt,
            currentStep: currentStep,
            workspacePath: inferredWorkspace,
            transcriptPath: url.path,
            source: .transcript,
            startedAt: startedAt,
            updatedAt: modificationDate,
            isSimulated: false,
            recentEvents: events
        )
    }

    public func scanClaude() -> (sessions: [AgentSession], warnings: [String]) {
        let projectsRoot = homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true)
        guard FileManager.default.fileExists(atPath: projectsRoot.path) else {
            return ([], [])
        }

        var files: [(url: URL, mtime: Date, fileSize: UInt64)] = []
        let cutoff = Date().addingTimeInterval(-recencyWindow)

        if let enumerator = FileManager.default.enumerator(
            at: projectsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "jsonl" {
                if let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                   vals.isRegularFile == true,
                   let mtime = vals.contentModificationDate,
                   mtime >= cutoff {
                    let fileSize = UInt64(max(0, vals.fileSize ?? 0))
                    files.append((fileURL, mtime, fileSize))
                }
            }
        }

        files.sort { $0.mtime > $1.mtime }
        var sessions: [AgentSession] = []
        var warnings: [String] = []

        for item in files.prefix(12) {
            if let cached = cachedSession(forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize) {
                sessions.append(cached)
                continue
            }
            do {
                if let session = try Self.parseClaudeTranscript(url: item.url, modificationDate: item.mtime) {
                    storeCachedSession(session, forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize)
                    sessions.append(session)
                }
            } catch {
                warnings.append("Claude log \(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (sessions, warnings)
    }

    public static func parseClaudeTranscript(url: URL, modificationDate: Date) throws -> AgentSession? {
        let lines = try readHeadAndTailLines(url: url, headBytes: 24_576, tailBytes: 98_304)
        guard !lines.isEmpty else { return nil }

        var sessionID = url.deletingPathExtension().lastPathComponent
        var cwd: String?
        var modelName: String?
        var startedAt = modificationDate
        var taskPrompt = ""
        var events: [AgentActivityEvent] = []

        var pendingToolID: String?
        var pendingToolName: String?
        var pendingToolSummary: String?
        var lastAssistantText: String?
        var sawFirstTimestamp = false

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            if let sid = (obj["sessionId"] as? String) ?? (obj["session_id"] as? String), !sid.isEmpty {
                sessionID = sid
            }
            if let dir = obj["cwd"] as? String, !dir.isEmpty {
                cwd = dir
            }
            let ts = (obj["timestamp"] as? String).flatMap { Self.parseISO8601($0) } ?? modificationDate
            if !sawFirstTimestamp {
                startedAt = ts
                sawFirstTimestamp = true
            }

            let type = (obj["type"] as? String) ?? ""
            let message = obj["message"] as? [String: Any]

            if type == "user" {
                if let text = message?["content"] as? String {
                    let cleaned = HookPayloadParser.cleanUserPrompt(text)
                    if !cleaned.isEmpty {
                        if taskPrompt.isEmpty || cleaned.count > 10 {
                            taskPrompt = cleaned
                        }
                        appendEvent(&events, at: ts, kind: "Prompt", summary: HookPayloadParser.singleLinePreview(cleaned))
                    }
                } else if let blocks = message?["content"] as? [[String: Any]] {
                    for block in blocks {
                        let bType = (block["type"] as? String) ?? ""
                        if bType == "text", let text = block["text"] as? String {
                            let cleaned = HookPayloadParser.cleanUserPrompt(text)
                            if !cleaned.isEmpty {
                                if taskPrompt.isEmpty || cleaned.count > 10 {
                                    taskPrompt = cleaned
                                }
                                appendEvent(&events, at: ts, kind: "Prompt", summary: HookPayloadParser.singleLinePreview(cleaned))
                            }
                        } else if bType == "tool_result" {
                            if let tid = block["tool_use_id"] as? String, tid == pendingToolID {
                                pendingToolID = nil
                                pendingToolName = nil
                            } else {
                                pendingToolID = nil
                            }
                        }
                    }
                }
            } else if type == "assistant" {
                if let m = message?["model"] as? String, !m.isEmpty {
                    modelName = m
                }
                if let blocks = message?["content"] as? [[String: Any]] {
                    for block in blocks {
                        let bType = (block["type"] as? String) ?? ""
                        if bType == "text", let text = block["text"] as? String, !text.isEmpty {
                            lastAssistantText = text
                            appendEvent(&events, at: ts, kind: "Reply", summary: HookPayloadParser.singleLinePreview(text))
                        } else if bType == "tool_use" {
                            let tName = (block["name"] as? String) ?? "Tool"
                            let tID = (block["id"] as? String) ?? UUID().uuidString
                            let tInput = block["input"] as? [String: Any]
                            let summary = HookPayloadParser.summarizeTool(name: tName, args: tInput)
                            pendingToolID = tID
                            pendingToolName = tName
                            pendingToolSummary = summary
                            let kind = (tName == "AskUserQuestion" || tName == "ExitPlanMode") ? "Question" : "Tool"
                            appendEvent(&events, at: ts, kind: kind, summary: summary)
                        }
                    }
                }
            }
        }

        if taskPrompt.isEmpty {
            taskPrompt = "Claude Code session"
        }

        let age = Date().timeIntervalSince(modificationDate)
        var status: AgentRunStatus = .completed
        var statusReason = "Turn completed"
        var currentStep: String? = lastAssistantText.map { HookPayloadParser.singleLinePreview($0) }

        if let toolName = pendingToolName {
            currentStep = pendingToolSummary ?? toolName
            if toolName == "AskUserQuestion" || toolName == "ExitPlanMode" {
                status = .needsInput
                statusReason = "Waiting for user answer"
            } else if age > 8 && age < 1800 {
                status = .needsInput
                statusReason = "Waiting for tool permission or command completion"
            } else if age <= 8 {
                status = .inProgress
                statusReason = "Running \(toolName)"
            }
        } else if age < 45 && lastAssistantText == nil {
            status = .inProgress
            statusReason = "Processing prompt"
        } else if let text = lastAssistantText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  text.hasSuffix("?"),
                  age < 1800 {
            status = .needsInput
            statusReason = "Waiting for user reply"
        }

        return AgentSession(
            id: "claude-\(sessionID)",
            provider: .claude,
            title: HookPayloadParser.workspaceTitle(from: cwd, fallback: "Claude"),
            modelName: modelName,
            status: status,
            statusReason: statusReason,
            taskPrompt: taskPrompt,
            currentStep: currentStep,
            workspacePath: cwd,
            transcriptPath: url.path,
            source: .transcript,
            startedAt: startedAt,
            updatedAt: modificationDate,
            isSimulated: false,
            recentEvents: events
        )
    }

    public func scanCodex() -> (sessions: [AgentSession], warnings: [String]) {
        let codexRoot = homeDirectory.appendingPathComponent(".codex/sessions", isDirectory: true)
        guard FileManager.default.fileExists(atPath: codexRoot.path) else {
            return ([], [])
        }

        var files: [(url: URL, mtime: Date, fileSize: UInt64)] = []
        let cutoff = Date().addingTimeInterval(-recencyWindow)

        if let enumerator = FileManager.default.enumerator(
            at: codexRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "jsonl" {
                if let vals = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                   vals.isRegularFile == true,
                   let mtime = vals.contentModificationDate,
                   mtime >= cutoff {
                    let fileSize = UInt64(max(0, vals.fileSize ?? 0))
                    files.append((fileURL, mtime, fileSize))
                }
            }
        }

        files.sort { $0.mtime > $1.mtime }
        var sessions: [AgentSession] = []
        var warnings: [String] = []

        for item in files.prefix(12) {
            if let cached = cachedSession(forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize) {
                sessions.append(cached)
                continue
            }
            do {
                if let session = try Self.parseCodexTranscript(url: item.url, modificationDate: item.mtime) {
                    storeCachedSession(session, forPath: item.url.path, mtime: item.mtime, fileSize: item.fileSize)
                    sessions.append(session)
                }
            } catch {
                warnings.append("Codex log \(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (sessions, warnings)
    }

    public static func parseCodexTranscript(url: URL, modificationDate: Date) throws -> AgentSession? {
        let lines = try readHeadAndTailLines(url: url, headBytes: 24_576, tailBytes: 98_304)
        guard !lines.isEmpty else { return nil }

        var sessionID = url.deletingPathExtension().lastPathComponent
        var cwd: String?
        var modelName: String?
        var startedAt = modificationDate
        var taskPrompt = ""
        var currentStep: String?
        var status: AgentRunStatus = .completed
        var statusReason = "Turn completed"
        var events: [AgentActivityEvent] = []
        var sawFirst = false

        for line in lines {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let ts = (obj["timestamp"] as? String).flatMap { Self.parseISO8601($0) } ?? modificationDate
            if !sawFirst {
                startedAt = ts
                sawFirst = true
            }

            let topType = (obj["type"] as? String) ?? ""
            let payload = (obj["payload"] as? [String: Any]) ?? obj

            if topType == "session_meta" {
                if let id = payload["id"] as? String, !id.isEmpty { sessionID = id }
                if let dir = payload["cwd"] as? String, !dir.isEmpty { cwd = dir }
                if let m = payload["model"] as? String, !m.isEmpty { modelName = m }
            } else if topType == "turn_context" {
                if let dir = payload["cwd"] as? String, !dir.isEmpty { cwd = dir }
                if let m = payload["model"] as? String, !m.isEmpty { modelName = m }
            } else {
                let pType = (payload["type"] as? String) ?? topType
                switch pType {
                case "user_message":
                    if let msg = payload["message"] as? String, !msg.isEmpty {
                        taskPrompt = HookPayloadParser.cleanUserPrompt(msg)
                        status = .inProgress
                        statusReason = "Executing Codex turn"
                        appendEvent(&events, at: ts, kind: "Prompt", summary: HookPayloadParser.singleLinePreview(taskPrompt))
                    }
                case "task_started":
                    status = .inProgress
                    statusReason = "Executing Codex turn"
                case "function_call":
                    let fnName = (payload["name"] as? String) ?? "command"
                    var step = fnName
                    if let argStr = payload["arguments"] as? String,
                       let argData = argStr.data(using: .utf8),
                       let argObj = try? JSONSerialization.jsonObject(with: argData) as? [String: Any] {
                        step = HookPayloadParser.summarizeTool(name: fnName, args: argObj)
                    }
                    status = .inProgress
                    statusReason = "Running \(fnName)"
                    currentStep = step
                    appendEvent(&events, at: ts, kind: "Tool", summary: step)
                case "exec_approval_request", "apply_patch_approval_request", "request_user_input":
                    status = .needsInput
                    statusReason = "Waiting for command approval"
                    let cmd = (payload["command"] as? [String])?.joined(separator: " ")
                        ?? (payload["message"] as? String)
                        ?? "Approve command in Codex terminal"
                    currentStep = HookPayloadParser.singleLinePreview(cmd)
                    appendEvent(&events, at: ts, kind: "Question", summary: currentStep ?? "Approval requested")
                case "agent_message":
                    if let msg = payload["message"] as? String, !msg.isEmpty {
                        currentStep = HookPayloadParser.singleLinePreview(msg)
                        appendEvent(&events, at: ts, kind: "Reply", summary: HookPayloadParser.singleLinePreview(msg))
                    }
                case "task_complete", "turn_complete":
                    status = .completed
                    statusReason = "Turn completed"
                    if let msg = payload["last_agent_message"] as? String, !msg.isEmpty {
                        currentStep = HookPayloadParser.singleLinePreview(msg)
                    }
                case "message":
                    let role = (payload["role"] as? String) ?? ""
                    if role == "user", let content = payload["content"] as? [[String: Any]] {
                        for item in content {
                            if let text = (item["text"] as? String) ?? (item["input_text"] as? String), !text.isEmpty {
                                let cleaned = HookPayloadParser.cleanUserPrompt(text)
                                if taskPrompt.isEmpty || cleaned.count > 10 {
                                    taskPrompt = cleaned
                                }
                            }
                        }
                    } else if role == "assistant", let content = payload["content"] as? [[String: Any]] {
                        for item in content {
                            if let text = (item["text"] as? String) ?? (item["output_text"] as? String), !text.isEmpty {
                                currentStep = HookPayloadParser.singleLinePreview(text)
                            }
                        }
                    }
                default:
                    break
                }
            }
        }

        if status == .inProgress && Date().timeIntervalSince(modificationDate) > 300 {
            status = .completed
            statusReason = "Session idle"
        }

        if taskPrompt.isEmpty {
            taskPrompt = "OpenAI Codex session"
        }

        return AgentSession(
            id: "codex-\(sessionID)",
            provider: .openai,
            title: HookPayloadParser.workspaceTitle(from: cwd, fallback: "Codex"),
            modelName: modelName,
            status: status,
            statusReason: statusReason,
            taskPrompt: taskPrompt,
            currentStep: currentStep,
            workspacePath: cwd,
            transcriptPath: url.path,
            source: .transcript,
            startedAt: startedAt,
            updatedAt: modificationDate,
            isSimulated: false,
            recentEvents: events
        )
    }

    private static func extractAntigravityToolSummary(name: String, args: [String: Any]?) -> String {
        guard let args = args else { return name }
        if name == "ask_question" {
            if let rawQuestions = args["questions"] {
                if let qArr = rawQuestions as? [[String: Any]],
                   let firstQ = qArr.first?["question"] as? String {
                    return "Question: \(HookPayloadParser.singleLinePreview(HookPayloadParser.unquoteJSONValue(firstQ)))"
                }
                if let qStr = rawQuestions as? String,
                   let data = qStr.data(using: .utf8),
                   let qArr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                   let firstQ = qArr.first?["question"] as? String {
                    return "Question: \(HookPayloadParser.singleLinePreview(firstQ))"
                }
            }
            return "Question waiting for user selection"
        }
        return HookPayloadParser.summarizeTool(name: name, args: args)
    }

    private static func extractWorkspace(fromTool name: String, args: [String: Any]?) -> String? {
        guard let args = args else { return nil }
        if let rawPath = args["Path"] as? String {
            let path = HookPayloadParser.unquoteJSONValue(rawPath)
            if isUserWorkspacePath(path) {
                return projectRoot(forFilePath: path)
            }
        }
        if let rawCmd = args["CommandLine"] as? String {
            let cmd = HookPayloadParser.unquoteJSONValue(rawCmd)
            for token in cmd.split(whereSeparator: { $0 == " " || $0 == "\"" || $0 == "'" }) {
                let s = String(token)
                if s.hasPrefix("/Users/") && isUserWorkspacePath(s) {
                    return projectRoot(forFilePath: s)
                }
            }
        }
        return nil
    }

    private static func isUserWorkspacePath(_ path: String) -> Bool {
        guard path.hasPrefix("/Users/") else { return false }
        let excludedFragments = ["/.gemini/", "/.claude/", "/.codex/", "/.config/", "/Library/"]
        for frag in excludedFragments where path.contains(frag) {
            return false
        }
        return true
    }

    private static func projectRoot(forFilePath path: String) -> String {
        rootCacheLock.lock()
        if let cached = projectRootCache[path] {
            rootCacheLock.unlock()
            return cached
        }
        rootCacheLock.unlock()

        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        var url = URL(fileURLWithPath: path)
        if exists && !isDir.boolValue {
            url = url.deletingLastPathComponent()
        } else if !exists && !url.pathExtension.isEmpty {
            url = url.deletingLastPathComponent()
        }

        // Walk up to find a .git or Package.swift / package.json root when present.
        var cursor = url
        var resolved = url.path
        for _ in 0..<5 {
            let markers = [".git", "Package.swift", "package.json", "Cargo.toml", "pyproject.toml", "go.mod"]
            var found = false
            for marker in markers {
                if FileManager.default.fileExists(atPath: cursor.appendingPathComponent(marker).path) {
                    resolved = cursor.path
                    found = true
                    break
                }
            }
            if found { break }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path || parent.path == "/Users" || parent.path == "/" {
                break
            }
            cursor = parent
        }

        rootCacheLock.lock()
        if projectRootCache.count > 256 {
            projectRootCache.removeAll(keepingCapacity: true)
        }
        projectRootCache[path] = resolved
        rootCacheLock.unlock()
        return resolved
    }

    private static func readHeadAndTailLines(url: URL, headBytes: Int, tailBytes: Int) throws -> [String] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let fileSize = Int(try handle.seekToEnd())
        if fileSize == 0 { return [] }

        if fileSize <= headBytes + tailBytes {
            try handle.seek(toOffset: 0)
            let data = try handle.readToEnd() ?? Data()
            let text = String(decoding: data, as: UTF8.self)
            return text.split(separator: "\n").map(String.init)
        }

        try handle.seek(toOffset: 0)
        let headData = try handle.read(upToCount: headBytes) ?? Data()
        let headText = String(decoding: headData, as: UTF8.self)
        var headLines = headText.split(separator: "\n").map(String.init)
        if !headLines.isEmpty {
            headLines.removeLast()
        }

        let tailOffset = UInt64(max(0, fileSize - tailBytes))
        try handle.seek(toOffset: tailOffset)
        let tailData = try handle.readToEnd() ?? Data()
        let tailText = String(decoding: tailData, as: UTF8.self)
        var tailLines = tailText.split(separator: "\n").map(String.init)
        if !tailLines.isEmpty {
            tailLines.removeFirst()
        }

        return headLines + tailLines
    }

    private static func appendEvent(
        _ events: inout [AgentActivityEvent],
        at date: Date,
        kind: String,
        summary: String
    ) {
        guard !summary.isEmpty else { return }
        if let last = events.last, last.kind == kind && last.summary == summary {
            return
        }
        events.append(AgentActivityEvent(timestamp: date, kind: kind, summary: summary))
        if events.count > 20 {
            events.removeFirst(events.count - 20)
        }
    }
}
