import Foundation

public enum HookTarget: String, CaseIterable, Identifiable, Sendable {
    case claude
    case antigravity
    case codex

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .codex: return "OpenAI Codex"
        }
    }

    public var configRelativePath: String {
        switch self {
        case .claude: return ".claude/settings.json"
        case .antigravity: return ".gemini/config/hooks.json"
        case .codex: return ".codex/hooks.json"
        }
    }
}

public struct HookTargetStatus: Identifiable, Sendable {
    public var target: HookTarget
    public var configPath: String
    public var isInstalled: Bool
    public var errorMessage: String?

    public var id: String { target.id }
}

public final class HookInstaller: @unchecked Sendable {
    public let homeDirectory: URL
    public let cliBinaryPath: String

    private static let markerToken = "agentspace hook"
    private static let cliMarkerToken = "agentspace-cli hook"
    private static let legacyMarkerToken = "agent-touchbar hook"

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cliBinaryPath: String? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.cliBinaryPath = cliBinaryPath ?? Self.resolveDefaultCLIBinaryPath(homeDirectory: homeDirectory)
    }

    public static func resolveDefaultCLIBinaryPath(homeDirectory: URL) -> String {
        if let bundleExec = Bundle.main.executableURL {
            let sibling = bundleExec.deletingLastPathComponent().appendingPathComponent("agentspace-cli")
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                return sibling.path
            }
        }
        let localBin = homeDirectory.appendingPathComponent(".local/bin/agentspace").path
        if FileManager.default.isExecutableFile(atPath: localBin) {
            return localBin
        }
        return ProcessInfo.processInfo.arguments.first ?? "agentspace"
    }

    public func configURL(for target: HookTarget) -> URL {
        homeDirectory.appendingPathComponent(target.configRelativePath, isDirectory: false)
    }

    public func inspectAll() -> [HookTargetStatus] {
        HookTarget.allCases.map { inspect(target: $0) }
    }

    public func inspect(target: HookTarget) -> HookTargetStatus {
        let url = configURL(for: target)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return HookTargetStatus(target: target, configPath: url.path, isInstalled: false, errorMessage: nil)
        }

        do {
            let data = try Data(contentsOf: url)
            let rawText = String(decoding: data, as: UTF8.self)
            _ = try JSONSerialization.jsonObject(with: data)
            let installed = rawText.contains(Self.markerToken)
                || rawText.contains(Self.cliMarkerToken)
                || rawText.contains("\"agentspace\"")
                || rawText.contains(Self.legacyMarkerToken)
                || rawText.contains("\"agent-touchbar\"")
            return HookTargetStatus(target: target, configPath: url.path, isInstalled: installed, errorMessage: nil)
        } catch {
            return HookTargetStatus(
                target: target,
                configPath: url.path,
                isInstalled: false,
                errorMessage: "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            )
        }
    }

    public func install(target: HookTarget) throws {
        let url = configURL(for: target)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var root: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            let existingData = try Data(contentsOf: url)
            let backupURL = url.appendingPathExtension("bak")
            try? existingData.write(to: backupURL, options: .atomic)
            if !existingData.isEmpty {
                guard let parsed = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                    throw NSError(domain: "HookInstaller", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "\(url.path) is not a JSON object."
                    ])
                }
                root = parsed
            }
        }

        let quotedCLI = shellQuote(cliBinaryPath)

        switch target {
        case .antigravity:
            let cmd = "\(quotedCLI) hook antigravity"
            let flatHandler: [[String: Any]] = [["type": "command", "command": cmd, "timeout": 5]]
            let groupedHandler: [[String: Any]] = [[
                "matcher": "*",
                "hooks": [["type": "command", "command": cmd, "timeout": 5]]
            ]]
            root.removeValue(forKey: "agent-touchbar")
            root["agentspace"] = [
                "enabled": true,
                "SessionStart": flatHandler,
                "PreInvocation": flatHandler,
                "PreToolUse": groupedHandler,
                "PostToolUse": groupedHandler,
                "Stop": flatHandler
            ]

        case .claude:
            let cmd = "\(quotedCLI) hook claude"
            var hooksObj = (root["hooks"] as? [String: Any]) ?? [:]
            for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop"] {
                var groups = (hooksObj[event] as? [[String: Any]]) ?? []
                groups.removeAll { groupContainsMarker($0) }
                groups.append([
                    "matcher": "",
                    "hooks": [["type": "command", "command": cmd]]
                ])
                hooksObj[event] = groups
            }
            root["hooks"] = hooksObj

        case .codex:
            let cmd = "\(quotedCLI) hook codex"
            var hooksObj = (root["hooks"] as? [String: Any]) ?? [:]
            for event in ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop"] {
                var groups = (hooksObj[event] as? [[String: Any]]) ?? []
                groups.removeAll { groupContainsMarker($0) }
                groups.append([
                    "matcher": "",
                    "hooks": [["type": "command", "command": cmd]]
                ])
                hooksObj[event] = groups
            }
            root["hooks"] = hooksObj
        }

        let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try outData.write(to: url, options: .atomic)
    }

    public func uninstall(target: HookTarget) throws {
        let url = configURL(for: target)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        switch target {
        case .antigravity:
            root.removeValue(forKey: "agentspace")
            root.removeValue(forKey: "agent-touchbar")
        case .claude, .codex:
            if var hooksObj = root["hooks"] as? [String: Any] {
                for (event, rawVal) in hooksObj {
                    if var groups = rawVal as? [[String: Any]] {
                        groups.removeAll { groupContainsMarker($0) }
                        hooksObj[event] = groups
                    }
                }
                root["hooks"] = hooksObj
            }
        }

        let outData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try outData.write(to: url, options: .atomic)
    }

    private func groupContainsMarker(_ group: [String: Any]) -> Bool {
        guard let inner = group["hooks"] as? [[String: Any]] else { return false }
        return inner.contains { item in
            guard let cmd = item["command"] as? String else { return false }
            return cmd.contains(Self.markerToken)
                || cmd.contains(Self.cliMarkerToken)
                || cmd.contains(Self.legacyMarkerToken)
        }
    }

    private func shellQuote(_ path: String) -> String {
        if path.contains(" ") || path.contains("\"") {
            let escaped = path.replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return path
    }
}
