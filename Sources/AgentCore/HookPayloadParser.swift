import Foundation

public enum HookPayloadParser {
    public static func cleanUserPrompt(_ raw: String) -> String {
        var text = raw
        if let startRange = text.range(of: "<USER_REQUEST>"),
           let endRange = text.range(of: "</USER_REQUEST>"),
           startRange.upperBound <= endRange.lowerBound {
            text = String(text[startRange.upperBound..<endRange.lowerBound])
        }
        let stripped = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.count > 400 {
            return String(stripped.prefix(397)) + "..."
        }
        return stripped
    }

    public static func workspaceTitle(from cwd: String?, fallback: String) -> String {
        guard let cwd = cwd, !cwd.isEmpty else { return fallback }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        return (name.isEmpty || name == "/") ? fallback : name
    }

    public static func parseHook(
        providerHint: String,
        rawData: Data,
        existingStore: AgentEventStore,
        callerContext: HookCallerContext? = nil
    ) throws -> AgentSession {
        guard let obj = try JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            throw NSError(domain: "HookPayloadParser", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Hook stdin payload must be a JSON object."
            ])
        }

        var session: AgentSession
        switch providerHint.lowercased() {
        case "claude", "claude-code":
            session = buildClaudeSession(json: obj, store: existingStore)
        case "antigravity", "agy":
            session = buildAntigravitySession(json: obj, store: existingStore)
        case "codex", "openai":
            session = buildCodexSession(json: obj, store: existingStore)
        default:
            session = buildGenericSession(providerHint: providerHint, json: obj, store: existingStore)
        }

        if let ctx = callerContext {
            if let pid = ctx.agentPID { session.pid = pid }
            if let tty = ctx.tty { session.tty = tty }
            if let term = ctx.terminalApp { session.terminalApp = term }
        }
        return session
    }

    private static func buildClaudeSession(json: [String: Any], store: AgentEventStore) -> AgentSession {
        let now = Date()
        let rawID = (json["session_id"] as? String) ?? (json["sessionId"] as? String) ?? "claude-default"
        let sessionID = "claude-\(rawID)"
        let existing = store.loadSession(id: sessionID)

        let cwd = (json["cwd"] as? String) ?? existing?.workspacePath
        let transcriptPath = (json["transcript_path"] as? String) ?? existing?.transcriptPath
        let model = (json["model"] as? String) ?? existing?.modelName
        let eventName = (json["hook_event_name"] as? String)
            ?? (json["type"] as? String)
            ?? "Update"

        var status: AgentRunStatus = existing?.status ?? .inProgress
        var statusReason = existing?.statusReason ?? "Active Claude session"
        var taskPrompt = existing?.taskPrompt ?? "Claude Code session"
        var currentStep = existing?.currentStep
        var events = existing?.recentEvents ?? []

        if let prompt = json["prompt"] as? String, !prompt.isEmpty {
            taskPrompt = cleanUserPrompt(prompt)
        }

        switch eventName {
        case "SessionStart":
            status = .inProgress
            statusReason = "Session started"
            appendEvent(&events, kind: "Status", summary: "Claude session started", at: now)
        case "UserPromptSubmit":
            status = .inProgress
            statusReason = "Processing prompt"
            currentStep = taskPrompt
            appendEvent(&events, kind: "Prompt", summary: taskPrompt, at: now)
        case "PreToolUse":
            let toolName = (json["tool_name"] as? String) ?? "Tool"
            let toolInput = json["tool_input"] as? [String: Any]
            let stepSummary = summarizeTool(name: toolName, args: toolInput)
            currentStep = stepSummary
            if toolName == "AskUserQuestion" || toolName == "ExitPlanMode" {
                status = .needsInput
                statusReason = "Waiting for user answer"
                appendEvent(&events, kind: "Question", summary: stepSummary, at: now)
            } else {
                status = .inProgress
                statusReason = "Running \(toolName)"
                appendEvent(&events, kind: "Tool", summary: stepSummary, at: now)
            }
        case "PostToolUse":
            let toolName = (json["tool_name"] as? String) ?? "Tool"
            status = .inProgress
            statusReason = "Completed \(toolName), thinking"
        case "Notification", "notification":
            let notifType = (json["notification_type"] as? String) ?? ""
            let msg = (json["message"] as? String) ?? "Claude requires attention"
            if notifType == "permission_prompt" || notifType == "elicitation_dialog" || notifType.isEmpty {
                status = .needsInput
                statusReason = "Waiting for tool permission or user input"
                currentStep = msg
                appendEvent(&events, kind: "Question", summary: msg, at: now)
            } else if notifType == "idle_prompt" {
                status = .completed
                statusReason = "Idle and waiting for next prompt"
                currentStep = msg
            }
        case "Stop", "SessionEnd":
            status = .completed
            statusReason = "Turn completed"
            if let lastMsg = json["last_assistant_message"] as? String, !lastMsg.isEmpty {
                currentStep = singleLinePreview(lastMsg)
                appendEvent(&events, kind: "Reply", summary: singleLinePreview(lastMsg), at: now)
            } else {
                appendEvent(&events, kind: "Status", summary: "Turn completed", at: now)
            }
        default:
            break
        }

        return AgentSession(
            id: sessionID,
            provider: .claude,
            title: workspaceTitle(from: cwd, fallback: "Claude Session"),
            modelName: model,
            status: status,
            statusReason: statusReason,
            taskPrompt: taskPrompt,
            currentStep: currentStep,
            workspacePath: cwd,
            transcriptPath: transcriptPath,
            pid: existing?.pid,
            tty: existing?.tty,
            terminalApp: existing?.terminalApp,
            source: .hook,
            startedAt: existing?.startedAt ?? now,
            updatedAt: now,
            isSimulated: false,
            recentEvents: events
        )
    }

    private static func buildAntigravitySession(json: [String: Any], store: AgentEventStore) -> AgentSession {
        let now = Date()
        let convID = (json["conversationId"] as? String) ?? "agy-default"
        let sessionID = "agy-\(convID)"
        let existing = store.loadSession(id: sessionID)

        let workspaces = json["workspacePaths"] as? [String]
        let cwd = workspaces?.first ?? (json["cwd"] as? String) ?? existing?.workspacePath
        let transcriptPath = (json["transcriptPath"] as? String) ?? existing?.transcriptPath
        let model = (json["modelName"] as? String) ?? existing?.modelName
        let eventName = (json["hookEventName"] as? String) ?? "PreInvocation"

        var status: AgentRunStatus = existing?.status ?? .inProgress
        var statusReason = existing?.statusReason ?? "Running Antigravity turn"
        var taskPrompt = existing?.taskPrompt ?? "Antigravity task"
        var currentStep = existing?.currentStep
        var events = existing?.recentEvents ?? []

        if let lastInput = json["lastUserInput"] as? String {
            let cleaned = cleanUserPrompt(lastInput)
            if !cleaned.isEmpty {
                taskPrompt = cleaned
            }
        }

        switch eventName {
        case "SessionStart":
            status = .inProgress
            statusReason = "Session initialized"
            appendEvent(&events, kind: "Status", summary: "Antigravity session started", at: now)
        case "PreInvocation":
            status = .inProgress
            statusReason = "Generating agent response"
            let invNum = (json["invocationNum"] as? Int) ?? 0
            if invNum == 0 && !taskPrompt.isEmpty {
                appendEvent(&events, kind: "Prompt", summary: taskPrompt, at: now)
            }
        case "PreToolUse":
            let toolCall = json["toolCall"] as? [String: Any]
            let toolName = (toolCall?["name"] as? String) ?? "tool"
            let args = toolCall?["args"] as? [String: Any]
            let stepSummary = summarizeTool(name: toolName, args: args)
            currentStep = stepSummary
            if toolName == "ask_question" {
                status = .needsInput
                statusReason = "Waiting for user answer"
                appendEvent(&events, kind: "Question", summary: stepSummary, at: now)
            } else {
                status = .inProgress
                statusReason = "Running \(toolName)"
                appendEvent(&events, kind: "Tool", summary: stepSummary, at: now)
            }
        case "PostToolUse":
            status = .inProgress
            statusReason = "Processing tool output"
        case "Stop":
            let reason = (json["terminationReason"] as? String) ?? "NO_TOOL_CALL"
            if reason == "ERROR" {
                status = .error
                let errText = (json["error"] as? String) ?? "Execution stopped with an error"
                statusReason = errText
                currentStep = errText
                appendEvent(&events, kind: "Status", summary: errText, at: now)
            } else {
                status = .completed
                statusReason = "Turn completed"
                appendEvent(&events, kind: "Status", summary: "Turn completed", at: now)
            }
        default:
            break
        }

        return AgentSession(
            id: sessionID,
            provider: .antigravity,
            title: workspaceTitle(from: cwd, fallback: "Antigravity"),
            modelName: model,
            status: status,
            statusReason: statusReason,
            taskPrompt: taskPrompt,
            currentStep: currentStep,
            workspacePath: cwd,
            transcriptPath: transcriptPath,
            pid: existing?.pid,
            tty: existing?.tty,
            terminalApp: existing?.terminalApp,
            source: .hook,
            startedAt: existing?.startedAt ?? now,
            updatedAt: now,
            isSimulated: false,
            recentEvents: events
        )
    }

    private static func buildCodexSession(json: [String: Any], store: AgentEventStore) -> AgentSession {
        let now = Date()
        let rawID = (json["session_id"] as? String)
            ?? (json["thread-id"] as? String)
            ?? (json["thread_id"] as? String)
            ?? "codex-default"
        let sessionID = "codex-\(rawID)"
        let existing = store.loadSession(id: sessionID)

        let cwd = (json["cwd"] as? String) ?? existing?.workspacePath
        let model = (json["model"] as? String) ?? existing?.modelName
        let eventName = (json["hook_event_name"] as? String)
            ?? (json["type"] as? String)
            ?? "Update"

        var status: AgentRunStatus = existing?.status ?? .inProgress
        var statusReason = existing?.statusReason ?? "Active Codex session"
        var taskPrompt = existing?.taskPrompt ?? "OpenAI Codex task"
        var currentStep = existing?.currentStep
        var events = existing?.recentEvents ?? []

        if let prompt = json["prompt"] as? String, !prompt.isEmpty {
            taskPrompt = cleanUserPrompt(prompt)
        } else if let inputMsgs = json["input-messages"] as? [String], let last = inputMsgs.last, !last.isEmpty {
            taskPrompt = cleanUserPrompt(last)
        }

        switch eventName {
        case "SessionStart", "UserPromptSubmit":
            status = .inProgress
            statusReason = "Executing Codex turn"
            appendEvent(&events, kind: "Prompt", summary: taskPrompt, at: now)
        case "PreToolUse":
            let toolName = (json["tool_name"] as? String) ?? "command"
            let toolInput = json["tool_input"] as? [String: Any]
            let stepSummary = summarizeTool(name: toolName, args: toolInput)
            status = .inProgress
            statusReason = "Running \(toolName)"
            currentStep = stepSummary
            appendEvent(&events, kind: "Tool", summary: stepSummary, at: now)
        case "approval-requested", "exec_approval_request":
            status = .needsInput
            statusReason = "Waiting for command approval"
            let msg = (json["message"] as? String) ?? "Approve command execution in Codex terminal"
            currentStep = msg
            appendEvent(&events, kind: "Question", summary: msg, at: now)
        case "Stop", "SessionEnd", "agent-turn-complete":
            status = .completed
            statusReason = "Turn completed"
            if let reply = (json["last_assistant_message"] as? String) ?? (json["last-assistant-message"] as? String),
               !reply.isEmpty {
                currentStep = singleLinePreview(reply)
                appendEvent(&events, kind: "Reply", summary: singleLinePreview(reply), at: now)
            } else {
                appendEvent(&events, kind: "Status", summary: "Turn completed", at: now)
            }
        default:
            break
        }

        return AgentSession(
            id: sessionID,
            provider: .openai,
            title: workspaceTitle(from: cwd, fallback: "Codex Session"),
            modelName: model,
            status: status,
            statusReason: statusReason,
            taskPrompt: taskPrompt,
            currentStep: currentStep,
            workspacePath: cwd,
            transcriptPath: existing?.transcriptPath,
            pid: existing?.pid,
            tty: existing?.tty,
            terminalApp: existing?.terminalApp,
            source: .hook,
            startedAt: existing?.startedAt ?? now,
            updatedAt: now,
            isSimulated: false,
            recentEvents: events
        )
    }

    private static func buildGenericSession(providerHint: String, json: [String: Any], store: AgentEventStore) -> AgentSession {
        let now = Date()
        let rawID = (json["id"] as? String) ?? (json["session_id"] as? String) ?? UUID().uuidString
        let provider = AgentProvider(identifier: providerHint)
        let sessionID = "\(provider.identifier)-\(rawID)"
        let existing = store.loadSession(id: sessionID)
        let cwd = (json["cwd"] as? String) ?? existing?.workspacePath
        let statusStr = (json["status"] as? String) ?? "in_progress"
        let status = AgentRunStatus(flexible: statusStr)
        let task = (json["task"] as? String) ?? existing?.taskPrompt ?? "\(provider.displayName) session"
        let step = (json["step"] as? String) ?? (json["message"] as? String) ?? existing?.currentStep

        var events = existing?.recentEvents ?? []
        if let step = step, !step.isEmpty {
            appendEvent(&events, kind: "Status", summary: step, at: now)
        }

        return AgentSession(
            id: sessionID,
            provider: provider,
            title: workspaceTitle(from: cwd, fallback: provider.displayName),
            modelName: (json["model"] as? String) ?? existing?.modelName,
            status: status,
            statusReason: status.label,
            taskPrompt: task,
            currentStep: step,
            workspacePath: cwd,
            source: .hook,
            startedAt: existing?.startedAt ?? now,
            updatedAt: now,
            isSimulated: false,
            recentEvents: events
        )
    }

    public static func summarizeTool(name: String, args: [String: Any]?) -> String {
        guard let args = args else { return name }

        if name == "ask_question" || name == "AskUserQuestion" {
            if let questions = args["questions"] as? [[String: Any]],
               let firstQ = questions.first?["question"] as? String {
                return "Question: \(singleLinePreview(unquoteJSONValue(firstQ)))"
            }
            return "Waiting for user answer"
        }

        if let summary = args["toolSummary"] as? String {
            let clean = unquoteJSONValue(summary)
            if !clean.isEmpty { return "\(name): \(clean)" }
        }
        if let cmd = (args["CommandLine"] as? String) ?? (args["command"] as? String) {
            return "\(name): \(singleLinePreview(unquoteJSONValue(cmd)))"
        }
        if let path = (args["Path"] as? String) ?? (args["file_path"] as? String) ?? (args["path"] as? String) {
            let cleanPath = unquoteJSONValue(path)
            return "\(name): \(URL(fileURLWithPath: cleanPath).lastPathComponent)"
        }
        if let query = args["query"] as? String {
            return "\(name): \(singleLinePreview(unquoteJSONValue(query)))"
        }
        return name
    }

    public static func unquoteJSONValue(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") {
            s = String(s.dropFirst().dropLast())
        }
        return s
    }

    public static func singleLinePreview(_ raw: String, limit: Int = 140) -> String {
        let single = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ")
            .joined(separator: " ")
        if single.count > limit {
            return String(single.prefix(limit - 3)) + "..."
        }
        return single
    }

    private static func appendEvent(
        _ events: inout [AgentActivityEvent],
        kind: String,
        summary: String,
        at date: Date
    ) {
        guard !summary.isEmpty else { return }
        if let last = events.last, last.kind == kind && last.summary == summary {
            return
        }
        events.append(AgentActivityEvent(timestamp: date, kind: kind, summary: summary))
        if events.count > 25 {
            events.removeFirst(events.count - 25)
        }
    }
}
