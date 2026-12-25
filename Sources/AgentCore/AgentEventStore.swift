import Foundation

public final class AgentEventStore: @unchecked Sendable {
    public let baseDirectory: URL
    public let sessionsDirectory: URL
    public let dismissedFileURL: URL

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(baseDirectory: URL? = nil) {
        let root = baseDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".agentspace", isDirectory: true)
        self.baseDirectory = root
        self.sessionsDirectory = root.appendingPathComponent("sessions", isDirectory: true)
        self.dismissedFileURL = root.appendingPathComponent("dismissed.json", isDirectory: false)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
    }

    public func fileURL(forSessionID id: String) -> URL {
        let safe = id.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                return ch
            }
            return "_"
        }
        let name = String(safe.prefix(96))
        return sessionsDirectory.appendingPathComponent("\(name.isEmpty ? "session" : name).json")
    }

    public func saveSession(_ session: AgentSession) throws {
        try ensureDirectories()
        let data = try encoder.encode(session)
        try data.write(to: fileURL(forSessionID: session.id), options: .atomic)
    }

    public func loadSession(id: String) -> AgentSession? {
        let url = fileURL(forSessionID: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(AgentSession.self, from: data)
    }

    public func loadSessions() -> (sessions: [AgentSession], warnings: [String]) {
        guard FileManager.default.fileExists(atPath: sessionsDirectory.path) else {
            return ([], [])
        }
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: sessionsDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            return ([], ["Could not read \(sessionsDirectory.path): \(error.localizedDescription)"])
        }

        var loaded: [AgentSession] = []
        var warnings: [String] = []
        let cutoff = Date().addingTimeInterval(-48 * 3600)

        for url in urls where url.pathExtension == "json" {
            do {
                let data = try Data(contentsOf: url)
                let session = try decoder.decode(AgentSession.self, from: data)
                if session.updatedAt >= cutoff || session.status == .needsInput || session.status == .inProgress {
                    loaded.append(session)
                }
            } catch {
                warnings.append("Invalid session file \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (loaded, warnings)
    }

    public func removeSession(id: String) throws {
        let url = fileURL(forSessionID: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func loadDismissedMap() -> [String: Date] {
        guard let data = try? Data(contentsOf: dismissedFileURL),
              let map = try? decoder.decode([String: Date].self, from: data) else {
            return [:]
        }
        return map
    }

    public func dismissSession(id: String, at date: Date = Date()) throws {
        try ensureDirectories()
        var map = loadDismissedMap()
        map[id] = date
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        map = map.filter { $0.value >= cutoff }
        let data = try encoder.encode(map)
        try data.write(to: dismissedFileURL, options: .atomic)
        try? removeSession(id: id)
    }

    public func clearCompletedSessions(currentSessions: [AgentSession]) throws -> Int {
        var count = 0
        for session in currentSessions where session.status == .completed || session.status == .error {
            try dismissSession(id: session.id, at: Date())
            count += 1
        }
        return count
    }

    public func clearSimulatedSessions() throws -> Int {
        let (loaded, _) = loadSessions()
        var removed = 0
        for session in loaded where session.isSimulated {
            try removeSession(id: session.id)
            removed += 1
        }
        return removed
    }

    public func seedSimulatedSessions() throws {
        let now = Date()

        let claudeSim = AgentSession(
            id: "sim-claude-migration",
            provider: .claude,
            title: "payments-service",
            modelName: "claude-sonnet-4",
            status: .needsInput,
            statusReason: "Waiting for confirmation before running schema migration",
            taskPrompt: "Add idempotency keys to webhook settlement table and verify rollback SQL.",
            currentStep: "Permission prompt: Run `psql -f migrations/014_add_idempotency_key.sql` against local dev DB?",
            workspacePath: "/Users/hoga/Documents/projects/agent-touchbar",
            gitBranch: "feat/idempotency-keys",
            source: .cli,
            startedAt: now.addingTimeInterval(-420),
            updatedAt: now.addingTimeInterval(-12),
            isSimulated: true,
            recentEvents: [
                AgentActivityEvent(timestamp: now.addingTimeInterval(-420), kind: "Prompt", summary: "Add idempotency keys to webhook settlement table and verify rollback SQL."),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-180), kind: "Tool", summary: "Edited migrations/014_add_idempotency_key.sql"),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-12), kind: "Question", summary: "Approve running local psql migration command?")
            ]
        )

        let codexSim = AgentSession(
            id: "sim-openai-tests",
            provider: .openai,
            title: "search-indexer",
            modelName: "codex-mini",
            status: .inProgress,
            statusReason: "Executing unit test suite",
            taskPrompt: "Fix tokenizer edge case on hyphenated query prefixes and run full tests.",
            currentStep: "Running command: cargo test tokenizer::prefix_cases",
            workspacePath: "/Users/hoga/Documents/projects/agent-touchbar",
            gitBranch: "fix/hyphen-prefix",
            source: .cli,
            startedAt: now.addingTimeInterval(-195),
            updatedAt: now.addingTimeInterval(-4),
            isSimulated: true,
            recentEvents: [
                AgentActivityEvent(timestamp: now.addingTimeInterval(-195), kind: "Prompt", summary: "Fix tokenizer edge case on hyphenated query prefixes and run full tests."),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-65), kind: "Tool", summary: "Updated src/tokenizer.rs"),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-4), kind: "Tool", summary: "cargo test tokenizer::prefix_cases")
            ]
        )

        let agySim = AgentSession(
            id: "sim-antigravity-docs",
            provider: .antigravity,
            title: "api-gateway",
            modelName: "Gemini Carbon",
            status: .completed,
            statusReason: "Turn completed with zero test failures",
            taskPrompt: "Extract rate-limiter middleware into standalone package and update integration tests.",
            currentStep: "All 18 middleware tests passed; summary ready for review.",
            workspacePath: "/Users/hoga/Documents/projects/agent-touchbar",
            gitBranch: "refactor/rate-limit",
            source: .cli,
            startedAt: now.addingTimeInterval(-760),
            updatedAt: now.addingTimeInterval(-95),
            isSimulated: true,
            recentEvents: [
                AgentActivityEvent(timestamp: now.addingTimeInterval(-760), kind: "Prompt", summary: "Extract rate-limiter middleware into standalone package and update integration tests."),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-240), kind: "Tool", summary: "Ran integration suite (18 passed)"),
                AgentActivityEvent(timestamp: now.addingTimeInterval(-95), kind: "Reply", summary: "All 18 middleware tests passed; summary ready for review.")
            ]
        )

        try saveSession(claudeSim)
        try saveSession(codexSim)
        try saveSession(agySim)
    }
}
