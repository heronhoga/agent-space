import Darwin
import Foundation

public struct LiveAgentProcess: Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var tty: String?
    public var stateFlags: String
    public var cpuPercent: Double
    public var provider: AgentProvider
    public var commandLine: String
    public var cwd: String?
    public var terminalApp: String?
}

public struct ProcessScanner {
    private struct RawProc {
        var pid: Int32
        var ppid: Int32
        var tty: String
        var stat: String
        var cpu: Double
        var comm: String
        var args: String
    }

    public init() {}

    public func scanRunningProcesses() -> [LiveAgentProcess] {
        guard let psOutput = runCommand("/bin/ps", arguments: ["-axo", "pid=,ppid=,tty=,stat=,pcpu=,comm=,args="]) else {
            return []
        }

        var table: [Int32: RawProc] = [:]
        var matched: [(proc: RawProc, provider: AgentProvider)] = []
        let selfPID = ProcessInfo.processInfo.processIdentifier

        for rawLine in psOutput.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let parts = trimmed.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: true)
            guard parts.count >= 6,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else {
                continue
            }
            if pid == selfPID { continue }
            let tty = String(parts[2])
            let stat = String(parts[3])
            let cpu = Double(parts[4]) ?? 0.0
            let comm = String(parts[5])
            let args = parts.count >= 7 ? String(parts[6]) : comm

            let proc = RawProc(pid: pid, ppid: ppid, tty: tty, stat: stat, cpu: cpu, comm: comm, args: args)
            table[pid] = proc

            if let provider = classifyAgentProcess(comm: comm, args: args) {
                matched.append((proc, provider))
            }
        }

        guard !matched.isEmpty else { return [] }

        return matched.map { entry in
            let ttyVal = (entry.proc.tty == "??" || entry.proc.tty.isEmpty) ? nil : entry.proc.tty
            let termApp = resolveTerminalAncestor(startPPID: entry.proc.ppid, table: table)
            let cwd = resolveWorkingDirectory(pid: entry.proc.pid)
            return LiveAgentProcess(
                pid: entry.proc.pid,
                ppid: entry.proc.ppid,
                tty: ttyVal,
                stateFlags: entry.proc.stat,
                cpuPercent: entry.proc.cpu,
                provider: entry.provider,
                commandLine: entry.proc.args,
                cwd: cwd,
                terminalApp: termApp
            )
        }
    }

    private func classifyAgentProcess(comm: String, args: String) -> AgentProvider? {
        if args.contains("agentspace") || args.contains("AgentSpace") || args.contains("agent-touchbar") || args.contains("AgentTouchBar") {
            return nil
        }

        let bin = URL(fileURLWithPath: comm).lastPathComponent.lowercased()
        let firstArgBin: String = {
            let tokens = args.split(separator: " ")
            guard let first = tokens.first else { return bin }
            let firstName = URL(fileURLWithPath: String(first)).lastPathComponent.lowercased()
            if (firstName == "node" || firstName.hasPrefix("python") || firstName == "env"), tokens.count >= 2 {
                return URL(fileURLWithPath: String(tokens[1])).lastPathComponent.lowercased()
            }
            return firstName
        }()

        for candidate in [bin, firstArgBin] {
            switch candidate {
            case "claude":
                return .claude
            case "codex":
                return .openai
            case "agy":
                if args.contains("language_server") || args.contains("--daemon") { return nil }
                return .antigravity
            case "aider":
                return .aider
            case "gemini":
                return .gemini
            case "goose":
                return .custom("Goose")
            case "opencode":
                return .custom("OpenCode")
            default:
                continue
            }
        }
        return nil
    }

    /// Queries the process working directory directly via macOS libproc (no lsof subprocess).
    private func resolveWorkingDirectory(pid: Int32) -> String? {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let res = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard res == size else { return nil }
        return withUnsafePointer(to: &vnodeInfo.pvi_cdir.vip_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                let path = String(cString: cstr)
                return path.hasPrefix("/") ? path : nil
            }
        }
    }

    /// Extracts the outermost macOS `.app` bundle name from an executable path
    /// (e.g. `Visual Studio Code.app/Contents/Frameworks/Code Helper.app/...` -> `"Visual Studio Code"`).
    public static func extractAppName(fromExecutablePath path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let components = URL(fileURLWithPath: path).pathComponents
        for comp in components {
            if comp.lowercased().hasSuffix(".app") {
                let rawName = String(comp.dropLast(4))
                guard !rawName.isEmpty else { continue }
                let lower = rawName.lowercased()
                if lower == "loginwindow" || lower == "agentspace" || lower == "agenttouchbar" {
                    return nil
                }
                if lower == "iterm" {
                    return "iTerm2"
                }
                return rawName
            }
        }
        return nil
    }

    private func resolveExecutablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    private func resolveTerminalAncestor(
        startPPID: Int32,
        table: [Int32: RawProc]
    ) -> String? {
        var cursor = startPPID
        for _ in 0..<16 {
            if cursor <= 1 { break }
            guard let proc = table[cursor] else { break }

            // First try exact kernel executable path via libproc (handles spaces in .app names like
            // "Visual Studio Code.app", "Sublime Text.app", "IntelliJ IDEA.app", etc.).
            if let fullPath = resolveExecutablePath(pid: cursor),
               let appName = Self.extractAppName(fromExecutablePath: fullPath) {
                return appName
            }

            // Fallback to ps comm + args matching if proc_pidpath is unavailable.
            let combined = "\(proc.comm) \(proc.args)".lowercased()
            if combined.contains("zed.app") || proc.comm.lowercased() == "zed" || proc.comm.lowercased().hasSuffix("/zed") {
                return "Zed"
            }
            if combined.contains("sublime text.app") || combined.contains("sublime_text") { return "Sublime Text" }
            if combined.contains("visual studio code") || combined.contains("code helper") { return "Visual Studio Code" }
            if combined.contains("vscodium") { return "VSCodium" }
            if combined.contains("windsurf") { return "Windsurf" }
            if combined.contains("cursor.app") || combined.contains("cursor helper") { return "Cursor" }
            if combined.contains("iterm") { return "iTerm2" }
            if combined.contains("terminal.app") || proc.comm.lowercased().hasSuffix("/terminal") { return "Terminal" }
            if combined.contains("ghostty") { return "Ghostty" }
            if combined.contains("kitty") { return "Kitty" }
            if combined.contains("warp") { return "Warp" }
            if combined.contains("wezterm") { return "WezTerm" }
            if combined.contains("alacritty") { return "Alacritty" }
            if combined.contains("hyper.app") { return "Hyper" }
            if combined.contains("tabby.app") { return "Tabby" }
            if combined.contains("antigravity") { return "Antigravity" }
            cursor = proc.ppid
        }
        return nil
    }

    private func runCommand(_ launchPath: String, arguments: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: launchPath) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }
}
