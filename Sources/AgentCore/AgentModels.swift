import Foundation

public enum AgentProvider: Hashable, Codable, Sendable {
    case claude
    case openai
    case antigravity
    case gemini
    case aider
    case cursor
    case custom(String)

    public init(identifier: String) {
        let cleaned = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        switch cleaned.lowercased() {
        case "claude", "claude-code", "anthropic":
            self = .claude
        case "openai", "codex", "openai-codex":
            self = .openai
        case "antigravity", "agy", "antigravity-cli", "antigravity-ide":
            self = .antigravity
        case "gemini", "gemini-cli":
            self = .gemini
        case "aider":
            self = .aider
        case "cursor", "cursor-agent":
            self = .cursor
        default:
            self = .custom(cleaned.isEmpty ? "Agent" : cleaned)
        }
    }

    public var identifier: String {
        switch self {
        case .claude: return "claude"
        case .openai: return "openai"
        case .antigravity: return "antigravity"
        case .gemini: return "gemini"
        case .aider: return "aider"
        case .cursor: return "cursor"
        case .custom(let name): return name.lowercased()
        }
    }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .openai: return "OpenAI Codex"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini CLI"
        case .aider: return "Aider"
        case .cursor: return "Cursor"
        case .custom(let name): return name
        }
    }

    public var monogram: String {
        switch self {
        case .claude: return "CL"
        case .openai: return "OA"
        case .antigravity: return "AG"
        case .gemini: return "GM"
        case .aider: return "AD"
        case .cursor: return "CR"
        case .custom(let name):
            let letters = name.uppercased().filter { $0.isLetter || $0.isNumber }
            if letters.count >= 2 {
                return String(letters.prefix(2))
            } else if let first = letters.first {
                return "\(first)A"
            }
            return "AG"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(identifier: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(identifier)
    }
}

public enum AgentRunStatus: String, Codable, CaseIterable, Sendable {
    case needsInput = "needs_input"
    case inProgress = "in_progress"
    case completed = "completed"
    case error = "error"

    public init(flexible raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "needs_input", "need_input", "needs-input", "waiting", "blocked", "input", "ask":
            self = .needsInput
        case "in_progress", "in-progress", "running", "working", "active":
            self = .inProgress
        case "completed", "complete", "done", "idle", "finished":
            self = .completed
        case "error", "failed", "fail":
            self = .error
        default:
            self = .inProgress
        }
    }

    public var label: String {
        switch self {
        case .needsInput: return "Needs Input"
        case .inProgress: return "In Progress"
        case .completed: return "Complete"
        case .error: return "Failed"
        }
    }

    public var touchBarShortLabel: String {
        switch self {
        case .needsInput: return "Input"
        case .inProgress: return "Running"
        case .completed: return "Done"
        case .error: return "Failed"
        }
    }

    public var symbolText: String {
        switch self {
        case .needsInput: return "?"
        case .inProgress: return ">"
        case .completed: return "✓"
        case .error: return "!"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .needsInput: return "exclamationmark.triangle.fill"
        case .inProgress: return "play.fill"
        case .completed: return "checkmark.circle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    public var sortPriority: Int {
        switch self {
        case .needsInput: return 0
        case .inProgress: return 1
        case .error: return 2
        case .completed: return 3
        }
    }
}

public enum AgentSourceKind: String, Codable, Sendable {
    case hook
    case cli
    case transcript
    case process

    public var label: String {
        switch self {
        case .hook: return "Lifecycle Hook"
        case .cli: return "CLI Report"
        case .transcript: return "Session Log"
        case .process: return "Live Process"
        }
    }
}

public struct AgentActivityEvent: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var timestamp: Date
    public var kind: String
    public var summary: String
    public var detail: String?

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        kind: String,
        summary: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.summary = summary
        self.detail = detail
    }
}

public struct AgentSession: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var provider: AgentProvider
    public var title: String
    public var modelName: String?
    public var status: AgentRunStatus
    public var statusReason: String
    public var taskPrompt: String
    public var currentStep: String?
    public var workspacePath: String?
    public var gitBranch: String?
    public var transcriptPath: String?
    public var pid: Int32?
    public var tty: String?
    public var terminalApp: String?
    public var source: AgentSourceKind
    public var startedAt: Date
    public var updatedAt: Date
    public var isSimulated: Bool
    public var recentEvents: [AgentActivityEvent]
    public var sessionIndexInProject: Int?

    public init(
        id: String,
        provider: AgentProvider,
        title: String,
        modelName: String? = nil,
        status: AgentRunStatus,
        statusReason: String,
        taskPrompt: String,
        currentStep: String? = nil,
        workspacePath: String? = nil,
        gitBranch: String? = nil,
        transcriptPath: String? = nil,
        pid: Int32? = nil,
        tty: String? = nil,
        terminalApp: String? = nil,
        source: AgentSourceKind,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        isSimulated: Bool = false,
        recentEvents: [AgentActivityEvent] = [],
        sessionIndexInProject: Int? = nil
    ) {
        self.id = id
        self.provider = provider
        self.title = title
        self.modelName = modelName
        self.status = status
        self.statusReason = statusReason
        self.taskPrompt = taskPrompt
        self.currentStep = currentStep
        self.workspacePath = workspacePath
        self.gitBranch = gitBranch
        self.transcriptPath = transcriptPath
        self.pid = pid
        self.tty = tty
        self.terminalApp = terminalApp
        self.source = source
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.isSimulated = isSimulated
        self.recentEvents = recentEvents
        self.sessionIndexInProject = sessionIndexInProject
    }

    public var effectiveTitle: String {
        let baseTitle = sessionIndexInProject.map { "\(title) #\($0)" } ?? title
        if isSimulated && !baseTitle.hasPrefix("[SIMULATED]") {
            return "[SIMULATED] \(baseTitle)"
        }
        return baseTitle
    }

    public var shortBranchLabel: String? {
        guard let raw = gitBranch?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.count <= 14 {
            return raw
        }
        if let lastSegment = raw.split(separator: "/").last, !lastSegment.isEmpty {
            let tail = String(lastSegment)
            if tail.count <= 14 { return tail }
            return String(tail.prefix(13)) + "."
        }
        return String(raw.prefix(13)) + "."
    }

    private var shortMultiSessionCue: String? {
        let cleanedTask = taskPrompt
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(separator: " ")
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let lowerTask = cleanedTask.lowercased()
        let genericPrompts: Set<String> = [
            "", "claude", "claude code session", "codex", "openai codex session",
            "openai codex task", "agy", "antigravity task", "aider", "gemini"
        ]
        let isGeneric = genericPrompts.contains(lowerTask)
            || lowerTask.hasPrefix("antigravity conversation ")
            || lowerTask.hasSuffix(" task") && lowerTask.count <= 20

        if !isGeneric {
            if cleanedTask.count <= 11 {
                return cleanedTask
            }
            return String(cleanedTask.prefix(10)).trimmingCharacters(in: .whitespaces) + "."
        }
        if let term = terminalApp, !term.isEmpty {
            return term.count <= 11 ? term : String(term.prefix(10)) + "."
        }
        if let tty = tty, !tty.isEmpty {
            return tty
        }
        return shortBranchLabel
    }

    public var touchBarChipTitle: String {
        let base = title.replacingOccurrences(of: "[SIMULATED] ", with: "")
        let prefix = isSimulated ? "[SIM] " : ""
        if let idx = sessionIndexInProject {
            let shortRepo = base.count > 9 ? String(base.prefix(8)) + "." : base
            if let cue = shortMultiSessionCue {
                return "\(prefix)\(shortRepo) #\(idx) · \(cue)"
            }
            return "\(prefix)\(shortRepo) #\(idx)"
        }
        if let branch = shortBranchLabel,
           branch.caseInsensitiveCompare(base) != .orderedSame {
            let shortRepo = base.count > 10 ? String(base.prefix(9)) + "." : base
            let shortBranch = branch.count > 12 ? String(branch.prefix(11)) + "." : branch
            return "\(prefix)\(shortRepo) · \(shortBranch)"
        }
        let trimmed = base.count > 14 ? String(base.prefix(13)) + "." : base
        return prefix + trimmed
    }

    public var workspaceDisplayPath: String {
        guard let path = workspacePath, !path.isEmpty else {
            return "Workspace not reported"
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            let suffix = String(path.dropFirst(home.count))
            return suffix.isEmpty ? "~" : "~" + suffix
        }
        return path
    }
}

public struct DiscoverySnapshot: Sendable {
    public var sessions: [AgentSession]
    public var warnings: [String]
    public var lastScanAt: Date

    public init(sessions: [AgentSession], warnings: [String], lastScanAt: Date = Date()) {
        self.sessions = sessions
        self.warnings = warnings
        self.lastScanAt = lastScanAt
    }
}
