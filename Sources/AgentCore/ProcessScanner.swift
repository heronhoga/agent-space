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
    public var sessionIDHint: String?
    public var startedAt: Date?

    public init(
        pid: Int32,
        ppid: Int32,
        tty: String?,
        stateFlags: String,
        cpuPercent: Double,
        provider: AgentProvider,
        commandLine: String,
        cwd: String?,
        terminalApp: String?,
        sessionIDHint: String? = nil,
        startedAt: Date? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.tty = tty
        self.stateFlags = stateFlags
        self.cpuPercent = cpuPercent
        self.provider = provider
        self.commandLine = commandLine
        self.cwd = cwd
        self.terminalApp = terminalApp
        self.sessionIDHint = sessionIDHint
        self.startedAt = startedAt
    }
}

public struct HookCallerContext: Sendable {
    public var agentPID: Int32?
    public var tty: String?
    public var terminalApp: String?

    public init(agentPID: Int32? = nil, tty: String? = nil, terminalApp: String? = nil) {
        self.agentPID = agentPID
        self.tty = tty
        self.terminalApp = terminalApp
    }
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
        scanRunningProcessesWithStatus().processes
    }

    public func scanRunningProcessesWithStatus() -> (processes: [LiveAgentProcess], succeeded: Bool) {
        guard let psOutput = runCommand("/bin/ps", arguments: ["-axww", "-o", "pid=,ppid=,tty=,stat=,pcpu=,comm=,args="]) else {
            return ([], false)
        }

        var table: [Int32: RawProc] = [:]
        var childrenByPPID: [Int32: [Int32]] = [:]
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
            if stat.contains("Z") { continue }
            let cpu = Double(parts[4]) ?? 0.0
            let comm = String(parts[5])
            let args = parts.count >= 7 ? String(parts[6]) : comm

            let proc = RawProc(pid: pid, ppid: ppid, tty: tty, stat: stat, cpu: cpu, comm: comm, args: args)
            table[pid] = proc
            childrenByPPID[ppid, default: []].append(pid)

            if let provider = classifyAgentProcess(comm: comm, args: args) {
                matched.append((proc, provider))
            }
        }

        guard !matched.isEmpty else { return ([], true) }

        let parentLookup: [Int32: Int32] = table.mapValues { $0.ppid }

        let rawLive: [LiveAgentProcess] = matched.map { entry in
            let ttyVal = (entry.proc.tty == "??" || entry.proc.tty.isEmpty) ? nil : entry.proc.tty
            let termApp = resolveTerminalAncestor(startPPID: entry.proc.ppid, table: table)
            let cwd = resolveWorkingDirectory(pid: entry.proc.pid)
            let hint = resolveSessionIDHint(
                pid: entry.proc.pid,
                provider: entry.provider,
                table: table,
                childrenByPPID: childrenByPPID
            )
            let startedAt = Self.resolveProcessStartDate(pid: entry.proc.pid)
            return LiveAgentProcess(
                pid: entry.proc.pid,
                ppid: entry.proc.ppid,
                tty: ttyVal,
                stateFlags: entry.proc.stat,
                cpuPercent: entry.proc.cpu,
                provider: entry.provider,
                commandLine: entry.proc.args,
                cwd: cwd,
                terminalApp: termApp,
                sessionIDHint: hint,
                startedAt: startedAt
            )
        }

        return (Self.deduplicateProcesses(rawLive, parentLookup: parentLookup), true)
    }

    /// Collapses duplicate agent processes that belong to the same terminal session:
    /// 1. Wrapper/launcher + child process of the same provider (e.g. `node codex` -> native `codex`,
    ///    forked Python workers for `aider`, or nested CLI invocations).
    /// 2. Multiple processes of the same provider attached to the same interactive TTY.
    public static func deduplicateProcesses(
        _ processes: [LiveAgentProcess],
        parentLookup: [Int32: Int32] = [:]
    ) -> [LiveAgentProcess] {
        guard processes.count > 1 else { return processes }

        var fullParentMap = parentLookup
        for p in processes where fullParentMap[p.pid] == nil {
            fullParentMap[p.pid] = p.ppid
        }

        var byPID: [Int32: LiveAgentProcess] = [:]
        for p in processes {
            byPID[p.pid] = p
        }

        // Step 1: Collapse descendant agent processes into their outermost matched ancestor of the same provider.
        var collapsedByRoot: [Int32: LiveAgentProcess] = [:]
        var rootOrder: [Int32] = []

        for proc in processes {
            var rootPID = proc.pid
            var cursor = proc.ppid
            var visited: Set<Int32> = [proc.pid]
            for _ in 0..<24 {
                guard cursor > 1, !visited.contains(cursor) else { break }
                visited.insert(cursor)
                if let ancestor = byPID[cursor], ancestor.provider == proc.provider {
                    rootPID = ancestor.pid
                }
                guard let nextParent = fullParentMap[cursor] else { break }
                cursor = nextParent
            }

            if var existing = collapsedByRoot[rootPID] {
                if proc.pid != rootPID {
                    existing.cpuPercent += proc.cpuPercent
                    if existing.tty == nil { existing.tty = proc.tty }
                    if existing.cwd == nil { existing.cwd = proc.cwd }
                    if existing.terminalApp == nil { existing.terminalApp = proc.terminalApp }
                    if existing.sessionIDHint == nil { existing.sessionIDHint = proc.sessionIDHint }
                    if let s = proc.startedAt {
                        existing.startedAt = existing.startedAt.map { min($0, s) } ?? s
                    }
                    if proc.stateFlags.contains("+") && !existing.stateFlags.contains("+") {
                        existing.stateFlags = proc.stateFlags
                    }
                    collapsedByRoot[rootPID] = existing
                }
            } else if let rootProc = byPID[rootPID] {
                var merged = rootProc
                if proc.pid != rootPID {
                    merged.cpuPercent += proc.cpuPercent
                    if merged.tty == nil { merged.tty = proc.tty }
                    if merged.cwd == nil { merged.cwd = proc.cwd }
                    if merged.terminalApp == nil { merged.terminalApp = proc.terminalApp }
                    if merged.sessionIDHint == nil { merged.sessionIDHint = proc.sessionIDHint }
                    if let s = proc.startedAt {
                        merged.startedAt = merged.startedAt.map { min($0, s) } ?? s
                    }
                    if proc.stateFlags.contains("+") && !merged.stateFlags.contains("+") {
                        merged.stateFlags = proc.stateFlags
                    }
                }
                collapsedByRoot[rootPID] = merged
                rootOrder.append(rootPID)
            }
        }

        let afterTreeCollapse = rootOrder.compactMap { collapsedByRoot[$0] }
        guard afterTreeCollapse.count > 1 else { return afterTreeCollapse }

        // Step 2: Collapse any remaining processes sharing the exact same non-nil TTY and provider.
        struct TTYProviderKey: Hashable {
            let tty: String
            let provider: AgentProvider
        }

        var groupedByTTY: [TTYProviderKey: [LiveAgentProcess]] = [:]
        var result: [LiveAgentProcess] = []
        var emittedKeys: Set<TTYProviderKey> = []

        for proc in afterTreeCollapse {
            if let tty = proc.tty, !tty.isEmpty {
                let key = TTYProviderKey(tty: tty, provider: proc.provider)
                groupedByTTY[key, default: []].append(proc)
            }
        }

        for proc in afterTreeCollapse {
            guard let tty = proc.tty, !tty.isEmpty else {
                result.append(proc)
                continue
            }
            let key = TTYProviderKey(tty: tty, provider: proc.provider)
            guard emittedKeys.insert(key).inserted,
                  let group = groupedByTTY[key],
                  !group.isEmpty else {
                continue
            }
            if group.count == 1 {
                result.append(group[0])
                continue
            }

            let sorted = group.sorted { lhs, rhs in
                let lhsFg = lhs.stateFlags.contains("+")
                let rhsFg = rhs.stateFlags.contains("+")
                if lhsFg != rhsFg { return lhsFg }
                if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
                return lhs.pid < rhs.pid
            }

            var canonical = sorted[0]
            for extra in sorted.dropFirst() {
                canonical.cpuPercent += extra.cpuPercent
                if canonical.cwd == nil { canonical.cwd = extra.cwd }
                if canonical.terminalApp == nil { canonical.terminalApp = extra.terminalApp }
                if canonical.sessionIDHint == nil { canonical.sessionIDHint = extra.sessionIDHint }
                if let s = extra.startedAt {
                    canonical.startedAt = canonical.startedAt.map { min($0, s) } ?? s
                }
            }
            result.append(canonical)
        }

        return result
    }

    /// Extracts an AgentSpace session ID hint from a file path or command line belonging
    /// to an agent process or its child processes (e.g. Antigravity brain path or Claude JSONL path).
    public static func extractSessionIDHint(fromPathOrArgs text: String, provider: AgentProvider) -> String? {
        guard !text.isEmpty else { return nil }

        switch provider {
        case .antigravity:
            let markers = [
                "/.gemini/antigravity-cli/brain/",
                "/.gemini/antigravity/brain/",
                "/.gemini/antigravity-ide/brain/"
            ]
            for marker in markers {
                if let range = text.range(of: marker) {
                    let remainder = text[range.upperBound...]
                    let convID = remainder.prefix(while: { ch in
                        ch != "/" && ch != " " && ch != "\"" && ch != "'" && ch != "\n" && ch != "\t"
                    })
                    if convID.count >= 8 {
                        return "agy-\(convID)"
                    }
                }
            }
            return nil

        case .claude:
            if let range = text.range(of: "/.claude/projects/") {
                let remainder = text[range.upperBound...]
                let pathToken = remainder.prefix(while: { ch in
                    ch != " " && ch != "\"" && ch != "'" && ch != "\n" && ch != "\t"
                })
                let pathStr = String(pathToken)
                if pathStr.hasSuffix(".jsonl"), !pathStr.contains("/subagents/") {
                    let fileName = URL(fileURLWithPath: pathStr).deletingPathExtension().lastPathComponent
                    if !fileName.isEmpty && !fileName.hasPrefix("agent-") {
                        return "claude-\(fileName)"
                    }
                }
            }
            let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\"" || $0 == "'" }).map(String.init)
            for idx in tokens.indices where (tokens[idx] == "--resume" || tokens[idx] == "--session-id") && idx + 1 < tokens.count {
                let candidate = tokens[idx + 1]
                if candidate.count >= 8 && !candidate.hasPrefix("-") {
                    return "claude-\(candidate)"
                }
            }
            return nil

        case .openai:
            if let range = text.range(of: "/.codex/sessions/") {
                let remainder = text[range.upperBound...]
                let pathToken = remainder.prefix(while: { ch in
                    ch != " " && ch != "\"" && ch != "'" && ch != "\n" && ch != "\t"
                })
                let pathStr = String(pathToken)
                if pathStr.hasSuffix(".jsonl") {
                    let stem = URL(fileURLWithPath: pathStr).deletingPathExtension().lastPathComponent
                    if stem.hasPrefix("rollout-"), stem.count > 36 {
                        let suffix = String(stem.suffix(36))
                        if isLikelyUUID(suffix) {
                            return "codex-\(suffix)"
                        }
                    }
                    if !stem.isEmpty {
                        return "codex-\(stem)"
                    }
                }
            }
            return nil

        default:
            return nil
        }
    }

    private static func isLikelyUUID(_ s: String) -> Bool {
        guard s.count == 36 else { return false }
        for (idx, ch) in s.enumerated() {
            if idx == 8 || idx == 13 || idx == 18 || idx == 23 {
                if ch != "-" { return false }
            } else if !ch.isHexDigit {
                return false
            }
        }
        return true
    }

    private func resolveSessionIDHint(
        pid: Int32,
        provider: AgentProvider,
        table: [Int32: RawProc],
        childrenByPPID: [Int32: [Int32]]
    ) -> String? {
        if let proc = table[pid],
           let direct = Self.extractSessionIDHint(fromPathOrArgs: proc.args, provider: provider) {
            return direct
        }

        // Check descendant command lines (e.g. `agy` running a script in its own brain directory).
        var queue = childrenByPPID[pid] ?? []
        var visited: Set<Int32> = [pid]
        var checked = 0
        while !queue.isEmpty && checked < 48 {
            let childPID = queue.removeFirst()
            guard visited.insert(childPID).inserted else { continue }
            checked += 1
            if let child = table[childPID],
               let hint = Self.extractSessionIDHint(fromPathOrArgs: child.args, provider: provider) {
                return hint
            }
            if let grandChildren = childrenByPPID[childPID] {
                queue.append(contentsOf: grandChildren)
            }
        }

        // Check open vnode file descriptors via macOS libproc (zero subprocesses), including direct children.
        if let fdHint = resolveSessionIDHintFromOpenFiles(pid: pid, provider: provider) {
            return fdHint
        }
        for childPID in (childrenByPPID[pid] ?? []).prefix(8) {
            if let fdHint = resolveSessionIDHintFromOpenFiles(pid: childPID, provider: provider) {
                return fdHint
            }
        }

        return nil
    }

    private func resolveSessionIDHintFromOpenFiles(pid: Int32, provider: AgentProvider) -> String? {
        guard provider == .antigravity || provider == .claude || provider == .openai else { return nil }
        let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferSize > 0 else { return nil }

        let fdStride = MemoryLayout<proc_fdinfo>.stride
        let count = Int(bufferSize) / fdStride
        guard count > 0 else { return nil }

        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let actualSize = fds.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_pidinfo(pid, PROC_PIDLISTFDS, 0, base, bufferSize)
        }
        guard actualSize > 0 else { return nil }

        let actualCount = min(count, Int(actualSize) / fdStride)
        let vnodeSize = Int32(MemoryLayout<vnode_fdinfowithpath>.size)

        for i in 0..<actualCount {
            let fd = fds[i]
            guard fd.proc_fdtype == PROX_FDTYPE_VNODE else { continue }
            var info = vnode_fdinfowithpath()
            let res = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, vnodeSize)
            guard res == vnodeSize else { continue }
            let path = withUnsafePointer(to: &info.pvip.vip_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                    String(cString: cstr)
                }
            }
            if let hint = Self.extractSessionIDHint(fromPathOrArgs: path, provider: provider) {
                return hint
            }
        }
        return nil
    }

    private func classifyAgentProcess(comm: String, args: String) -> AgentProvider? {
        let bin = URL(fileURLWithPath: comm).lastPathComponent.lowercased()
        if bin.contains("agentspace") || bin.contains("agent-touchbar") || bin.contains("agenttouchbar") {
            return nil
        }

        let firstArgBin: String = {
            let tokens = args.split(separator: " ").map(String.init)
            guard !tokens.isEmpty else { return bin }
            var idx = 0
            while idx < tokens.count {
                let name = URL(fileURLWithPath: tokens[idx]).lastPathComponent.lowercased()
                if name == "env" {
                    idx += 1
                    while idx < tokens.count && (tokens[idx].hasPrefix("-") || tokens[idx].contains("=")) {
                        idx += 1
                    }
                    continue
                }
                if name == "node" || name.hasPrefix("python") || name == "bun" || name == "deno" {
                    idx += 1
                    while idx < tokens.count && tokens[idx].hasPrefix("-") {
                        idx += 1
                    }
                    continue
                }
                return name
            }
            return bin
        }()

        if firstArgBin.contains("agentspace") || firstArgBin.contains("agent-touchbar") || firstArgBin.contains("agenttouchbar") {
            return nil
        }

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

    private static func resolveBSDInfo(pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let res = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard res == size else { return nil }
        return info
    }

    private static func resolveProcessStartDate(pid: Int32) -> Date? {
        guard let info = resolveBSDInfo(pid: pid), info.pbi_start_tvsec > 0 else {
            return nil
        }
        let secs = TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000.0
        return Date(timeIntervalSince1970: secs)
    }

    private static func resolveExecutablePathStatic(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Walks parent PIDs via macOS libproc (zero subprocesses) when `agentspace-cli hook` runs
    /// so each hooked session deterministically records its owning CLI PID, TTY, and terminal app.
    public static func resolveCurrentHookCallerContext() -> HookCallerContext {
        let cliNames: Set<String> = ["claude", "codex", "agy", "aider", "gemini", "goose", "opencode"]
        var agentPID: Int32?
        var ttyName: String?
        var terminalApp: String?

        var cursor = getppid()
        var visited: Set<Int32> = [getpid()]

        for _ in 0..<18 {
            guard cursor > 1, visited.insert(cursor).inserted else { break }
            guard let bsd = resolveBSDInfo(pid: cursor) else { break }

            if ttyName == nil, bsd.e_tdev != 0, bsd.e_tdev != UInt32.max {
                if let rawDev = devname(dev_t(bitPattern: bsd.e_tdev), S_IFCHR) {
                    let name = String(cString: rawDev)
                    if !name.isEmpty && name != "??" {
                        ttyName = name
                    }
                }
            }

            let execPath = resolveExecutablePathStatic(pid: cursor) ?? ""
            let execBase = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
            let commName: String = {
                var copy = bsd.pbi_comm
                return withUnsafePointer(to: &copy) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { cstr in
                        String(cString: cstr).lowercased()
                    }
                }
            }()

            if !execBase.contains("agentspace") && !commName.contains("agentspace") {
                if cliNames.contains(execBase) || cliNames.contains(commName) {
                    // Keep outermost matching CLI ancestor (collapsing wrapper + native child).
                    if !execPath.contains("language_server") {
                        agentPID = cursor
                    }
                }
            }

            if terminalApp == nil, !execPath.isEmpty, let app = extractAppName(fromExecutablePath: execPath) {
                terminalApp = app
            }

            cursor = Int32(bsd.pbi_ppid)
        }

        return HookCallerContext(agentPID: agentPID, tty: ttyName, terminalApp: terminalApp)
    }

    private func resolveExecutablePath(pid: Int32) -> String? {
        Self.resolveExecutablePathStatic(pid: pid)
    }

    private func resolveTerminalAncestor(
        startPPID: Int32,
        table: [Int32: RawProc]
    ) -> String? {
        var cursor = startPPID
        var visited: Set<Int32> = []
        for _ in 0..<18 {
            if cursor <= 1 || !visited.insert(cursor).inserted { break }
            guard let proc = table[cursor] else { break }

            // First try exact kernel executable path via libproc (handles spaces in .app names like
            // "Visual Studio Code.app", "Sublime Text.app", "IntelliJ IDEA.app", etc.).
            if let fullPath = resolveExecutablePath(pid: cursor),
               let appName = Self.extractAppName(fromExecutablePath: fullPath) {
                return appName
            }

            // Fallback to ps comm + args matching if proc_pidpath is unavailable.
            let combined = "\(proc.comm) \(proc.args)".lowercased()
            let baseComm = URL(fileURLWithPath: proc.comm).lastPathComponent.lowercased()
            if (baseComm == "tmux" || baseComm.hasPrefix("tmux:") || baseComm == "screen") && proc.ppid <= 1 {
                // Hop from detached tmux/screen server daemon to an attached client with a real TTY.
                if let client = table.values.first(where: { candidate in
                    candidate.pid != proc.pid
                        && candidate.ppid > 1
                        && candidate.tty != "??"
                        && !candidate.tty.isEmpty
                        && URL(fileURLWithPath: candidate.comm).lastPathComponent.lowercased().hasPrefix(baseComm == "screen" ? "screen" : "tmux")
                }) {
                    cursor = client.ppid
                    continue
                }
            }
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
