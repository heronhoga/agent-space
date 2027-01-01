import AgentCore
import Darwin
import Foundation

enum CLI {
    static func run() -> Int32 {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printUsage()
            return 0
        }

        let rest = Array(args.dropFirst())
        switch subcommand {
        case "list", "ls", "status":
            return runList(args: rest)
        case "report":
            return runReport(args: rest)
        case "hook":
            return runHook(args: rest)
        case "simulate":
            return runSimulate()
        case "clear":
            return runClear(args: rest)
        case "hooks-status":
            return runHooksStatus()
        case "install-hooks":
            return runModifyHooks(args: rest, install: true)
        case "uninstall-hooks":
            return runModifyHooks(args: rest, install: false)
        case "version", "-v", "--version":
            print(AppVersion.current.cliDisplay)
            return 0
        case "-h", "--help", "help":
            printUsage()
            return 0
        default:
            fputs("Unknown command '\(subcommand)'. Run 'agentspace help' for usage.\n", stderr)
            return 1
        }
    }

    private static func runList(args: [String]) -> Int32 {
        let coordinator = AgentCoordinator()
        let snapshot = coordinator.discoverNow()

        if args.contains("--json") {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(snapshot.sessions),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return 0
        }

        if snapshot.sessions.isEmpty {
            print("No active or recent agent sessions detected.")
            return 0
        }

        for session in snapshot.sessions {
            let header = "[\(session.provider.monogram)] \(session.status.symbolText) \(session.effectiveTitle) (\(session.status.label))"
            let step = session.currentStep ?? session.statusReason
            print("\(header)\n    Provider:  \(session.provider.displayName)\(session.modelName.map { " (\($0))" } ?? "")\n    Workspace: \(session.workspaceDisplayPath)\n    Task:      \(HookPayloadParser.singleLinePreview(session.taskPrompt, limit: 100))\n    Step:      \(HookPayloadParser.singleLinePreview(step, limit: 100))")
        }
        return 0
    }

    private static func runReport(args: [String]) -> Int32 {
        let opts = parseFlags(args)
        let providerRaw = opts["--provider"] ?? "custom"
        let provider = AgentProvider(identifier: providerRaw)
        let id = opts["--id"] ?? "\(provider.identifier)-cli"
        let status = AgentRunStatus(flexible: opts["--status"] ?? "in_progress")
        let cwd = opts["--cwd"] ?? FileManager.default.currentDirectoryPath
        let isSim = args.contains("--simulated")

        let store = AgentEventStore()
        let existing = store.loadSession(id: id)
        let now = Date()

        let title = opts["--name"]
            ?? existing?.title
            ?? HookPayloadParser.workspaceTitle(from: cwd, fallback: provider.displayName)
        let task = opts["--task"]
            ?? existing?.taskPrompt
            ?? "\(provider.displayName) task"
        let step = opts["--step"] ?? existing?.currentStep
        let reason = opts["--reason"] ?? status.label
        let model = opts["--model"] ?? existing?.modelName
        let pid = opts["--pid"].flatMap(Int32.init) ?? existing?.pid
        let tty = opts["--tty"] ?? existing?.tty

        var events = existing?.recentEvents ?? []
        let eventSummary = step ?? reason
        events.append(AgentActivityEvent(timestamp: now, kind: status == .needsInput ? "Question" : "Status", summary: eventSummary))
        if events.count > 25 {
            events.removeFirst(events.count - 25)
        }

        let session = AgentSession(
            id: id,
            provider: provider,
            title: title,
            modelName: model,
            status: status,
            statusReason: reason,
            taskPrompt: task,
            currentStep: step,
            workspacePath: cwd,
            transcriptPath: existing?.transcriptPath,
            pid: pid,
            tty: tty,
            terminalApp: existing?.terminalApp,
            source: .cli,
            startedAt: existing?.startedAt ?? now,
            updatedAt: now,
            isSimulated: isSim || (existing?.isSimulated ?? false),
            recentEvents: events
        )

        do {
            try store.saveSession(session)
            print("Recorded \(session.effectiveTitle) [\(session.status.label)]")
            return 0
        } catch {
            fputs("Failed to save session: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func runHook(args: [String]) -> Int32 {
        let providerHint = args.first ?? "generic"
        let store = AgentEventStore()

        let rawData: Data
        if args.count >= 2, let argData = args[1].data(using: .utf8), !argData.isEmpty {
            rawData = argData
        } else {
            rawData = FileHandle.standardInput.readDataToEndOfFile()
        }

        if !rawData.isEmpty {
            let callerContext = ProcessScanner.resolveCurrentHookCallerContext()
            if let session = try? HookPayloadParser.parseHook(
                providerHint: providerHint,
                rawData: rawData,
                existingStore: store,
                callerContext: callerContext
            ) {
                try? store.saveSession(session)
            }
        }

        // Antigravity protojson and Claude Code hooks expect valid JSON on stdout.
        FileHandle.standardOutput.write(Data("{}\n".utf8))
        return 0
    }

    private static func runSimulate() -> Int32 {
        let store = AgentEventStore()
        do {
            try store.seedSimulatedSessions()
            print("Created 3 [SIMULATED] sessions (Claude Needs Input, OpenAI In Progress, Antigravity Complete).")
            return 0
        } catch {
            fputs("Failed to seed simulated sessions: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func runClear(args: [String]) -> Int32 {
        let store = AgentEventStore()
        let opts = parseFlags(args)

        do {
            if let id = opts["--id"] {
                try store.dismissSession(id: id)
                print("Dismissed session \(id).")
                return 0
            }
            if args.contains("--simulated") {
                let removed = try store.clearSimulatedSessions()
                print("Removed \(removed) [SIMULATED] session(s).")
                return 0
            }
            if args.contains("--completed") {
                let all = AgentCoordinator(eventStore: store).discoverNow().sessions
                let count = try store.clearCompletedSessions(currentSessions: all)
                print("Dismissed \(count) completed session(s).")
                return 0
            }
            let (stored, _) = store.loadSessions()
            for s in stored {
                try store.removeSession(id: s.id)
            }
            print("Cleared \(stored.count) stored CLI/hook session file(s).")
            return 0
        } catch {
            fputs("Clear failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func runHooksStatus() -> Int32 {
        let installer = HookInstaller()
        for item in installer.inspectAll() {
            let state = item.isInstalled ? "Installed" : "Not Installed"
            print("\(item.target.displayName): \(state) (\(item.configPath))")
            if let err = item.errorMessage {
                print("  Error: \(err)")
            }
        }
        return 0
    }

    private static func runModifyHooks(args: [String], install: Bool) -> Int32 {
        let targetArg = (args.first ?? "all").lowercased()
        let targets: [HookTarget]
        if targetArg == "all" {
            targets = HookTarget.allCases
        } else if let single = HookTarget(rawValue: targetArg) {
            targets = [single]
        } else {
            fputs("Specify target: claude, antigravity, codex, or all.\n", stderr)
            return 1
        }

        let selfPath = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let installer = HookInstaller(cliBinaryPath: selfPath)
        var exitCode: Int32 = 0

        for target in targets {
            do {
                if install {
                    try installer.install(target: target)
                    print("Installed lifecycle hooks for \(target.displayName) -> \(installer.configURL(for: target).path)")
                } else {
                    try installer.uninstall(target: target)
                    print("Removed lifecycle hooks for \(target.displayName)")
                }
            } catch {
                fputs("\(target.displayName) error: \(error.localizedDescription)\n", stderr)
                exitCode = 1
            }
        }
        return exitCode
    }

    private static func parseFlags(_ args: [String]) -> [String: String] {
        var result: [String: String] = [:]
        var i = 0
        while i < args.count {
            let key = args[i]
            if key.hasPrefix("--") {
                if i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                    result[key] = args[i + 1]
                    i += 2
                    continue
                } else {
                    result[key] = "true"
                }
            }
            i += 1
        }
        return result
    }

    private static func printUsage() {
        let text = """
        agentspace: Companion CLI for AgentSpace on macOS

        Commands:
          list [--json]
              List running and recent local agent sessions.

          report --id <id> --provider <claude|openai|antigravity|gemini|aider|custom> \\
                 --status <in_progress|needs_input|completed|error> \\
                 [--name <title>] [--task <prompt>] [--step <detail>] [--cwd <dir>] [--model <name>] [--simulated]
              Push or update an agent session state on the Touch Bar.

          hook <claude|antigravity|codex>
              Read lifecycle hook event JSON from stdin and emit {}.

          simulate
              Create 3 [SIMULATED] sessions to test Needs Input, In Progress, and Complete states.

          clear [--simulated | --completed | --id <session-id>]
              Remove simulated, completed, or specific stored sessions.

          hooks-status
              Inspect lifecycle hook installation status for Claude Code, Antigravity, and OpenAI Codex.

          install-hooks <claude|antigravity|codex|all>
          uninstall-hooks <claude|antigravity|codex|all>
              Install or remove observational lifecycle hooks (creates .bak backup first).

          version, --version, -v
              Print the installed AgentSpace CLI version and build number.
        """
        print(text)
    }
}

exit(CLI.run())
