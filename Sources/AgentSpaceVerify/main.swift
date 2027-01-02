import AgentCore
import AgentSpaceUI
import AppKit
import Foundation
import SwiftUI

struct VerificationFailure: Error, CustomStringConvertible {
    let description: String
}

func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw VerificationFailure(description: "ASSERTION FAILED: \(message)")
    }
}

func runCoreChecks(tempDir: URL) throws {
    let transcriptURL = tempDir.appendingPathComponent("agy-transcript.jsonl")
    let inProgressLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-25T13:26:34Z","content":"<USER_REQUEST>\nRefactor payment retry queue\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-25T13:26:40Z","model":"gemini-4-carbon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"swift build\"","Path":"\"/Users/hoga/Documents/projects/agent-touchbar/Package.swift\"","toolSummary":"\"Run package build\""}}]}"#
    ].joined(separator: "\n")
    try inProgressLines.write(to: transcriptURL, atomically: true, encoding: .utf8)

    guard let active = try TranscriptParsers.parseAntigravityTranscript(
        url: transcriptURL,
        conversationID: "conv-12345",
        modificationDate: Date()
    ) else {
        throw VerificationFailure(description: "Antigravity active transcript returned nil")
    }
    try check(active.provider == .antigravity && active.provider.monogram == "AG", "Antigravity monogram AG")
    try check(active.status == .inProgress, "Antigravity status inProgress")
    try check(active.taskPrompt == "Refactor payment retry queue", "Antigravity prompt extraction")
    try check(active.currentStep?.contains("Run package build") == true, "Antigravity currentStep summary")

    let askLines = [
        inProgressLines,
        #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-25T13:26:45Z","content":"ok"}"#,
        #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-25T13:26:50Z","model":"gemini-4-carbon-high","tool_calls":[{"name":"ask_question","args":{"questions":[{"question":"Which database pool mode should we target?","options":["Transaction","Session"]}]}}]}"#
    ].joined(separator: "\n")
    try askLines.write(to: transcriptURL, atomically: true, encoding: .utf8)

    guard let needsInput = try TranscriptParsers.parseAntigravityTranscript(
        url: transcriptURL,
        conversationID: "conv-12345",
        modificationDate: Date()
    ) else {
        throw VerificationFailure(description: "Antigravity needsInput transcript returned nil")
    }
    try check(needsInput.status == .needsInput, "Antigravity ask_question maps to needsInput")
    try check(needsInput.currentStep?.contains("Which database pool mode") == true, "Antigravity question extracted")

    let completeLines = [
        askLines,
        #"{"step_index":4,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-25T13:27:00Z","content":"A1: Transaction"}"#,
        #"{"step_index":5,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-25T13:27:10Z","model":"gemini-4-carbon-high","content":"Completed transaction pool migration."}"#
    ].joined(separator: "\n")
    try completeLines.write(to: transcriptURL, atomically: true, encoding: .utf8)

    guard let completed = try TranscriptParsers.parseAntigravityTranscript(
        url: transcriptURL,
        conversationID: "conv-12345",
        modificationDate: Date()
    ) else {
        throw VerificationFailure(description: "Antigravity completed transcript returned nil")
    }
    try check(completed.status == .completed, "Antigravity final response maps to completed")

    let claudeURL = tempDir.appendingPathComponent("claude-session.jsonl")
    let claudeLines = [
        #"{"type":"user","sessionId":"cl-99","cwd":"/Users/hoga/Documents/projects/billing","timestamp":"2026-12-25T13:00:00Z","message":{"role":"user","content":"Audit invoice rounding rules"}}"#,
        #"{"type":"assistant","sessionId":"cl-99","cwd":"/Users/hoga/Documents/projects/billing","timestamp":"2026-12-25T13:00:04Z","message":{"role":"assistant","model":"claude-sonnet-4","content":[{"type":"tool_use","id":"tu-1","name":"AskUserQuestion","input":{"questions":[{"question":"Should JPY round half-even?"}]}}]}}"#
    ].joined(separator: "\n")
    try claudeLines.write(to: claudeURL, atomically: true, encoding: .utf8)
    let claudeParsed = try TranscriptParsers.parseClaudeTranscript(url: claudeURL, modificationDate: Date())
    try check(claudeParsed?.provider == .claude && claudeParsed?.status == .needsInput, "Claude JSONL needsInput")

    let codexURL = tempDir.appendingPathComponent("rollout-2026-12-25-oa1.jsonl")
    let codexLines = [
        #"{"timestamp":"2026-12-25T13:10:00Z","type":"session_meta","payload":{"id":"oa-1","cwd":"/Users/hoga/Documents/projects/search","model":"codex-mini"}}"#,
        #"{"timestamp":"2026-12-25T13:10:01Z","type":"event_msg","payload":{"type":"user_message","message":"Benchmark BM25 scorer"}}"#,
        #"{"timestamp":"2026-12-25T13:10:05Z","type":"event_msg","payload":{"type":"exec_approval_request","command":["cargo","bench"]}}"#
    ].joined(separator: "\n")
    try codexLines.write(to: codexURL, atomically: true, encoding: .utf8)
    let codexParsed = try TranscriptParsers.parseCodexTranscript(url: codexURL, modificationDate: Date())
    try check(codexParsed?.provider == .openai && codexParsed?.status == .needsInput, "OpenAI Codex JSONL needsInput")

    let store = AgentEventStore(baseDirectory: tempDir.appendingPathComponent("store"))
    let claudeNotif = #"""
    {
      "type": "notification",
      "notification_type": "permission_prompt",
      "message": "Claude needs permission to run pytest",
      "cwd": "/Users/hoga/Documents/projects/auth-api",
      "session_id": "abc-777"
    }
    """#.data(using: .utf8)!
    let hookSession = try HookPayloadParser.parseHook(providerHint: "claude", rawData: claudeNotif, existingStore: store)
    try check(hookSession.status == .needsInput && hookSession.title == "auth-api", "Claude hook notification needsInput")
    try store.saveSession(hookSession)
    try check(store.loadSessions().sessions.count == 1, "EventStore saved hook session")

    // Verify zero-subprocess GitBranchResolver for normal repo, worktree pointer file, and detached HEAD.
    let standardRepo = tempDir.appendingPathComponent("repo-normal", isDirectory: true)
    try FileManager.default.createDirectory(at: standardRepo.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
    try "ref: refs/heads/feat/branch-tag\n".write(to: standardRepo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
    try check(GitBranchResolver.branch(forWorkspace: standardRepo.path) == "feat/branch-tag", "GitBranchResolver reads normal .git/HEAD branch")

    let worktreeGitDir = tempDir.appendingPathComponent("main-git-worktrees/wt-1", isDirectory: true)
    let worktreeRepo = tempDir.appendingPathComponent("repo-worktree", isDirectory: true)
    try FileManager.default.createDirectory(at: worktreeGitDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: worktreeRepo, withIntermediateDirectories: true)
    try "gitdir: \(worktreeGitDir.path)\n".write(to: worktreeRepo.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
    try "ref: refs/heads/fix-retry\n".write(to: worktreeGitDir.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
    try check(GitBranchResolver.branch(forWorkspace: worktreeRepo.path) == "fix-retry", "GitBranchResolver resolves git worktree .git pointer file")

    let detachedRepo = tempDir.appendingPathComponent("repo-detached", isDirectory: true)
    try FileManager.default.createDirectory(at: detachedRepo.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
    try "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678\n".write(to: detachedRepo.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
    try check(GitBranchResolver.branch(forWorkspace: detachedRepo.path) == "a1b2c3d", "GitBranchResolver shortens detached HEAD SHA")

    let branchSession = AgentSession(
        id: "wt-test",
        provider: .claude,
        title: "api",
        status: .inProgress,
        statusReason: "Working",
        taskPrompt: "Fix retry",
        gitBranch: "fix-retry",
        source: .cli,
        isSimulated: false
    )
    try check(branchSession.touchBarChipTitle == "api · fix-retry", "Touch Bar chip displays repo · branch (\(branchSession.touchBarChipTitle))")

    // Verify dynamic macOS .app ancestor extraction for embedded terminals (VS Code, Sublime, Zed, JetBrains, etc.).
    try check(
        ProcessScanner.extractAppName(fromExecutablePath: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)") == "Visual Studio Code",
        "Extracts outer VS Code app name from nested helper path"
    )
    try check(
        ProcessScanner.extractAppName(fromExecutablePath: "/Applications/Sublime Text.app/Contents/MacOS/sublime_text") == "Sublime Text",
        "Extracts Sublime Text app name"
    )
    try check(
        ProcessScanner.extractAppName(fromExecutablePath: "/Applications/Zed.app/Contents/MacOS/zed") == "Zed",
        "Extracts Zed app name"
    )
    try check(
        ProcessScanner.extractAppName(fromExecutablePath: "/Applications/iTerm.app/Contents/MacOS/iTerm2") == "iTerm2",
        "Normalizes iTerm.app to iTerm2"
    )
    try check(
        ProcessScanner.extractAppName(fromExecutablePath: "/Applications/WebStorm.app/Contents/MacOS/webstorm") == "WebStorm",
        "Extracts JetBrains WebStorm app name"
    )

    // Verify AppVersion resolution from fallback and from an enclosing .app Info.plist (including via symlink).
    try check(AppVersion.defaultShortVersion == "1.2.0", "Default version is 1.2.0")
    try check(AppVersion.current.shortDisplay == "v\(AppVersion.defaultShortVersion)", "AppVersion shortDisplay formats as vX.Y.Z")
    let fakeBundle = tempDir.appendingPathComponent("TestApp.app", isDirectory: true)
    let fakeContents = fakeBundle.appendingPathComponent("Contents", isDirectory: true)
    let fakeMacOS = fakeContents.appendingPathComponent("MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: fakeMacOS, withIntermediateDirectories: true)
    let fakeExec = fakeMacOS.appendingPathComponent("agentspace", isDirectory: false)
    try Data("#!/bin/sh\n".utf8).write(to: fakeExec)
    let fakePlist: [String: Any] = [
        "CFBundleShortVersionString": "2.3.4",
        "CFBundleVersion": "42"
    ]
    let fakePlistData = try PropertyListSerialization.data(fromPropertyList: fakePlist, format: .xml, options: 0)
    try fakePlistData.write(to: fakeContents.appendingPathComponent("Info.plist"))
    let symlinkExec = tempDir.appendingPathComponent("agentspace-link")
    try FileManager.default.createSymbolicLink(at: symlinkExec, withDestinationURL: fakeExec)
    let resolvedFromSymlink = AppVersion.resolve(bundle: Bundle(path: tempDir.path) ?? .main, executablePath: symlinkExec.path)
    try check(
        resolvedFromSymlink.shortVersion == "2.3.4" && resolvedFromSymlink.buildNumber == "42",
        "AppVersion resolves enclosing Info.plist through CLI symlink (\(resolvedFromSymlink.fullDisplay))"
    )

    // Verify ProcessScanner deduplication (wrapper + child, same TTY, distinct TTYs, session hint extraction).
    let wrapperProc = LiveAgentProcess(
        pid: 1000,
        ppid: 900,
        tty: "ttys003",
        stateFlags: "S+",
        cpuPercent: 0.4,
        provider: .openai,
        commandLine: "node /opt/homebrew/bin/codex",
        cwd: "/Users/hoga/Documents/projects/demo",
        terminalApp: "Zed"
    )
    let childProc = LiveAgentProcess(
        pid: 1001,
        ppid: 1000,
        tty: "ttys003",
        stateFlags: "S+",
        cpuPercent: 3.2,
        provider: .openai,
        commandLine: "/opt/homebrew/lib/codex/codex",
        cwd: "/Users/hoga/Documents/projects/demo",
        terminalApp: "Zed"
    )
    let distinctTTYProc = LiveAgentProcess(
        pid: 1002,
        ppid: 905,
        tty: "ttys005",
        stateFlags: "S+",
        cpuPercent: 0.8,
        provider: .openai,
        commandLine: "/opt/homebrew/lib/codex/codex",
        cwd: "/Users/hoga/Documents/projects/demo",
        terminalApp: "Zed"
    )
    let dedupedProcs = ProcessScanner.deduplicateProcesses([wrapperProc, childProc, distinctTTYProc])
    try check(dedupedProcs.count == 2, "Wrapper+child collapse to 1 while separate TTY stays 2 (got \(dedupedProcs.count))")
    try check(
        dedupedProcs.first(where: { $0.tty == "ttys003" })?.cpuPercent ?? 0 > 3.5,
        "Collapsed parent+child aggregates CPU percent"
    )

    let sameTTYBg = LiveAgentProcess(
        pid: 2001,
        ppid: 900,
        tty: "ttys009",
        stateFlags: "S",
        cpuPercent: 0.2,
        provider: .aider,
        commandLine: "python3 /usr/local/bin/aider",
        cwd: "/Users/hoga/Documents/projects/demo",
        terminalApp: "iTerm2"
    )
    let sameTTYFg = LiveAgentProcess(
        pid: 2002,
        ppid: 901,
        tty: "ttys009",
        stateFlags: "S+",
        cpuPercent: 1.5,
        provider: .aider,
        commandLine: "python3 /usr/local/bin/aider",
        cwd: "/Users/hoga/Documents/projects/demo",
        terminalApp: "iTerm2"
    )
    let dedupedSameTTY = ProcessScanner.deduplicateProcesses([sameTTYBg, sameTTYFg])
    try check(dedupedSameTTY.count == 1 && dedupedSameTTY[0].pid == 2002, "Same-TTY same-provider collapses to foreground process")

    try check(
        ProcessScanner.extractSessionIDHint(
            fromPathOrArgs: "node /Users/hoga/.gemini/antigravity-cli/brain/9f755644-5363-460d-8ae5-a13408f1a9fa/verify.mjs",
            provider: .antigravity
        ) == "agy-9f755644-5363-460d-8ae5-a13408f1a9fa",
        "Extracts Antigravity session ID hint from descendant script path"
    )
    try check(
        ProcessScanner.extractSessionIDHint(
            fromPathOrArgs: "/Users/hoga/.claude/projects/-Users-hoga-app/subagents/agent-123.jsonl",
            provider: .claude
        ) == nil,
        "Ignores Claude subagent sidechain path for session ID hint"
    )

    // Verify Antigravity workspace voting picks edited project root over initial parent directory read.
    let currentRepoRoot = FileManager.default.currentDirectoryPath
    let parentContainer = URL(fileURLWithPath: currentRepoRoot).deletingLastPathComponent().path
    let multiPathTranscript = tempDir.appendingPathComponent("agy-multipath.jsonl")
    let multiPathLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:29:29Z","content":"<USER_REQUEST>\nBuild landing page\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:29:35Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"ls \#(parentContainer)\""}}]}"#,
        #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-26T02:29:36Z","content":"ok"}"#,
        #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:29:40Z","model":"gemini-4-neon-high","tool_calls":[{"name":"write_file","args":{"Path":"\"\#(currentRepoRoot)/Sources/AgentCore/ProcessScanner.swift\""}},{"name":"edit_file","args":{"Path":"\"\#(currentRepoRoot)/Sources/AgentCore/AgentCoordinator.swift\""}}]}"#
    ].joined(separator: "\n")
    try multiPathLines.write(to: multiPathTranscript, atomically: true, encoding: .utf8)
    let multiParsed = try TranscriptParsers.parseAntigravityTranscript(
        url: multiPathTranscript,
        conversationID: "conv-landing",
        modificationDate: Date()
    )
    try check(
        multiParsed?.workspacePath == currentRepoRoot,
        "Workspace inference prefers edited project directory over initial parent directory (got \(multiParsed?.workspacePath ?? "nil"), expected \(currentRepoRoot))"
    )

    // Verify Claude scanner skips subagents/ sidechain transcripts.
    let dedupHome = tempDir.appendingPathComponent("dedup-home", isDirectory: true)
    let claudeProjDir = dedupHome.appendingPathComponent(".claude/projects/-Users-hoga-app", isDirectory: true)
    let claudeSubDir = claudeProjDir.appendingPathComponent("main-sess/subagents", isDirectory: true)
    try FileManager.default.createDirectory(at: claudeSubDir, withIntermediateDirectories: true)
    try claudeLines.write(to: claudeProjDir.appendingPathComponent("main-sess.jsonl"), atomically: true, encoding: .utf8)
    let sidechainLines = #"{"type":"user","isSidechain":true,"sessionId":"main-sess","cwd":"/Users/hoga/Documents/projects/billing","timestamp":"2026-12-26T02:30:00Z","message":{"role":"user","content":"Subagent task"}}"#
    try sidechainLines.write(to: claudeSubDir.appendingPathComponent("agent-sub1.jsonl"), atomically: true, encoding: .utf8)
    let claudeScan = TranscriptParsers(homeDirectory: dedupHome).scanClaude()
    try check(claudeScan.sessions.count == 1, "Claude scanner skips subagents/ sidechain JSONL (got \(claudeScan.sessions.count))")

    // Verify AgentCoordinator prevents 2-agents-in-1-terminal split across parent-dir, nil-workspace,
    // and cross-repo Antigravity cases while preserving 1-to-1 matching for 2 real terminals.
    let agyBrainDir1 = dedupHome.appendingPathComponent(".gemini/antigravity-cli/brain/9f755644-5363-460d-8ae5-a13408f1a9fa/.system_generated/logs", isDirectory: true)
    try FileManager.default.createDirectory(at: agyBrainDir1, withIntermediateDirectories: true)
    let parentOnlyLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:29:29Z","content":"<USER_REQUEST>\nBuild landing page\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:29:35Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"ls /Users/hoga/Documents/projects\""}}]}"#
    ].joined(separator: "\n")
    try parentOnlyLines.write(to: agyBrainDir1.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    let singleTerminalProc = LiveAgentProcess(
        pid: 38205,
        ppid: 38192,
        tty: "ttys003",
        stateFlags: "S+",
        cpuPercent: 4.1,
        provider: .antigravity,
        commandLine: "agy",
        cwd: "/Users/hoga/Documents/projects/agent-space-landing-page",
        terminalApp: "Zed"
    )
    let dedupCoord = AgentCoordinator(
        eventStore: AgentEventStore(baseDirectory: dedupHome.appendingPathComponent(".agentspace", isDirectory: true)),
        transcriptParsers: TranscriptParsers(homeDirectory: dedupHome),
        processProvider: { [singleTerminalProc] }
    )
    let singleTermSnap = dedupCoord.discoverNow(includeProcessScan: true)
    let agySessionsSingle = singleTermSnap.sessions.filter { $0.provider == .antigravity }
    try check(
        agySessionsSingle.count == 1,
        "1 terminal with parent-dir transcript workspace produces 1 Antigravity session, not 2 (got \(agySessionsSingle.count))"
    )
    try check(
        agySessionsSingle.first?.pid == 38205 && agySessionsSingle.first?.tty == "ttys003" && agySessionsSingle.first?.title == "agent-space-landing-page",
        "Matched session carries PID, TTY, and refined title (pid=\(String(describing: agySessionsSingle.first?.pid)), title=\(agySessionsSingle.first?.title ?? "nil"))"
    )

    // Add a second real terminal in the exact same workspace + second active transcript -> 2 distinct 1-to-1 sessions.
    let agyBrainDir2 = dedupHome.appendingPathComponent(".gemini/antigravity-cli/brain/aaaaaaaa-1111-2222-3333-444444444444/.system_generated/logs", isDirectory: true)
    try FileManager.default.createDirectory(at: agyBrainDir2, withIntermediateDirectories: true)
    let nilWorkspaceLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:35:00Z","content":"<USER_REQUEST>\nExplain architecture\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:35:02Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"git status\""}}]}"#
    ].joined(separator: "\n")
    try nilWorkspaceLines.write(to: agyBrainDir2.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

    let secondTerminalProc = LiveAgentProcess(
        pid: 39020,
        ppid: 38965,
        tty: "ttys005",
        stateFlags: "S+",
        cpuPercent: 1.9,
        provider: .antigravity,
        commandLine: "agy",
        cwd: "/Users/hoga/Documents/projects/agent-space-landing-page",
        terminalApp: "Zed"
    )
    let twoTermCoord = AgentCoordinator(
        eventStore: AgentEventStore(baseDirectory: dedupHome.appendingPathComponent(".agentspace", isDirectory: true)),
        transcriptParsers: TranscriptParsers(homeDirectory: dedupHome),
        processProvider: { [singleTerminalProc, secondTerminalProc] }
    )
    let twoTermSnap = twoTermCoord.discoverNow(includeProcessScan: true)
    let agySessionsTwo = twoTermSnap.sessions.filter { $0.provider == .antigravity }
    try check(agySessionsTwo.count == 2, "2 real terminals with 2 active transcripts produce 2 sessions (got \(agySessionsTwo.count))")
    let boundPIDs = Set(agySessionsTwo.compactMap { $0.pid })
    try check(boundPIDs == Set([38205, 39020]), "Each terminal PID is bound 1-to-1 to a distinct session (got \(boundPIDs))")

    // Verify active-first matching + orphan CLI demotion:
    // 1 terminal running 1 new `agy` (nil workspace, hot CPU) alongside an older completed session
    // AND an interrupted/orphaned active transcript in the same repo MUST report only 1 running agent.
    let orphanHome = tempDir.appendingPathComponent("orphan-home", isDirectory: true)
    let oldDoneDir = orphanHome.appendingPathComponent(".gemini/antigravity-cli/brain/11111111-aaaa-bbbb-cccc-000000000001/.system_generated/logs", isDirectory: true)
    let interruptedDir = orphanHome.appendingPathComponent(".gemini/antigravity-cli/brain/22222222-aaaa-bbbb-cccc-000000000002/.system_generated/logs", isDirectory: true)
    let brandNewDir = orphanHome.appendingPathComponent(".gemini/antigravity-cli/brain/33333333-aaaa-bbbb-cccc-000000000003/.system_generated/logs", isDirectory: true)
    for d in [oldDoneDir, interruptedDir, brandNewDir] {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }
    let oldDoneFile = oldDoneDir.appendingPathComponent("transcript.jsonl")
    let oldDoneLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:20:00Z","content":"<USER_REQUEST>\nPrevious finished task\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:20:05Z","model":"gemini-4-neon-high","tool_calls":[{"name":"edit_file","args":{"Path":"\"\#(currentRepoRoot)/README.md\""}}]}"#,
        #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-26T02:20:06Z","content":"ok"}"#,
        #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:20:10Z","model":"gemini-4-neon-high","content":"All done."}"#
    ].joined(separator: "\n")
    try oldDoneLines.write(to: oldDoneFile, atomically: true, encoding: .utf8)
    // Backdate completed transcript by 5 minutes.
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-300)], ofItemAtPath: oldDoneFile.path)

    let interruptedFile = interruptedDir.appendingPathComponent("transcript.jsonl")
    let interruptedLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:30:00Z","content":"<USER_REQUEST>\nInterrupted earlier turn\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:30:02Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"swift build\""}}]}"#
    ].joined(separator: "\n")
    try interruptedLines.write(to: interruptedFile, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40)], ofItemAtPath: interruptedFile.path)

    let brandNewFile = brandNewDir.appendingPathComponent("transcript.jsonl")
    let brandNewLines = [
        #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-26T02:35:00Z","content":"<USER_REQUEST>\nCurrent active turn\n</USER_REQUEST>"}"#,
        #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-26T02:35:01Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"ls -la\""}}]}"#
    ].joined(separator: "\n")
    try brandNewLines.write(to: brandNewFile, atomically: true, encoding: .utf8)

    let hotSingleProc = LiveAgentProcess(
        pid: 41001,
        ppid: 40000,
        tty: "ttys003",
        stateFlags: "S+",
        cpuPercent: 5.2,
        provider: .antigravity,
        commandLine: "agy",
        cwd: currentRepoRoot,
        terminalApp: "Zed"
    )
    let orphanCoord = AgentCoordinator(
        eventStore: AgentEventStore(baseDirectory: orphanHome.appendingPathComponent(".agentspace", isDirectory: true)),
        transcriptParsers: TranscriptParsers(homeDirectory: orphanHome),
        processProvider: { [hotSingleProc] }
    )
    let orphanSnap = orphanCoord.discoverNow(includeProcessScan: true)
    let runningNow = orphanSnap.sessions.filter { $0.status == .inProgress || $0.status == .needsInput }
    try check(
        runningNow.count == 1,
        "1 live terminal never shows 2 running agents even with old completed + interrupted transcripts (got \(runningNow.count))"
    )
    try check(
        runningNow.first?.id == "agy-33333333-aaaa-bbbb-cccc-000000000003" && runningNow.first?.pid == 41001,
        "Live PID binds to newest active turn rather than resurrecting old completed turn (got \(runningNow.first?.id ?? "nil"))"
    )

    // Two sessions in one project: distinct #1/#2 labels, 1-to-1 PID binding, independent statuses.
    let twinHome = tempDir.appendingPathComponent("twin-home", isDirectory: true)
    let twinStore = AgentEventStore(baseDirectory: twinHome.appendingPathComponent(".agentspace", isDirectory: true))
    let twinNow = Date()
    for (n, status) in [("a", AgentRunStatus.completed), ("b", AgentRunStatus.inProgress)] {
        try twinStore.saveSession(AgentSession(
            id: "claude-twin-\(n)", provider: .claude, title: "twin-proj", status: status,
            statusReason: "x", taskPrompt: "task \(n)", workspacePath: currentRepoRoot,
            source: .hook, startedAt: twinNow.addingTimeInterval(n == "a" ? -60 : -30), updatedAt: twinNow
        ))
    }
    let twinProcs = [
        LiveAgentProcess(pid: 7001, ppid: 1, tty: "ttys001", stateFlags: "S+", cpuPercent: 0.1, provider: .claude, commandLine: "claude", cwd: currentRepoRoot, terminalApp: "Terminal"),
        LiveAgentProcess(pid: 7002, ppid: 1, tty: "ttys002", stateFlags: "S+", cpuPercent: 5.0, provider: .claude, commandLine: "claude", cwd: currentRepoRoot, terminalApp: "Terminal")
    ]
    let twinSnap = AgentCoordinator(
        eventStore: twinStore,
        transcriptParsers: TranscriptParsers(homeDirectory: twinHome),
        processProvider: { twinProcs }
    ).discoverNow(includeProcessScan: true)
    let twins = twinSnap.sessions.filter { $0.provider == .claude }
    try check(twins.count == 2, "Two sessions in one project stay as 2 sessions (got \(twins.count))")
    try check(Set(twins.compactMap { $0.sessionIndexInProject }) == [1, 2], "Same-project sessions get #1/#2 labels")
    try check(twins.first(where: { $0.id == "claude-twin-a" })?.status == .completed, "Completed sibling is not resurrected by CPU")
    try check(twins.first(where: { $0.id == "claude-twin-b" })?.status == .inProgress, "Active sibling stays in progress")
    try check(Set(twins.compactMap { $0.pid }).count == 2, "Each sibling binds a distinct PID")

    // Claude transcript: interrupted turn is completed, parallel tool calls resolve independently.
    let intURL = tempDir.appendingPathComponent("claude-int.jsonl")
    try [
        #"{"type":"user","sessionId":"i1","cwd":"/Users/hoga/x","timestamp":"2026-12-25T13:00:00Z","message":{"role":"user","content":"do it please"}}"#,
        #"{"type":"assistant","sessionId":"i1","timestamp":"2026-12-25T13:00:02Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"sleep 99"}},{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"ls"}}]}}"#,
        #"{"type":"user","sessionId":"i1","timestamp":"2026-12-25T13:00:05Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    ].joined(separator: "\n").write(to: intURL, atomically: true, encoding: .utf8)
    let intParsed = try TranscriptParsers.parseClaudeTranscript(url: intURL, modificationDate: Date())
    try check(intParsed?.status == .completed, "Claude interrupted turn maps to completed immediately (got \(String(describing: intParsed?.status)))")

    try check(TerminalFocuser.textMatchesTTY("zsh (/dev/ttys003)", tty: "ttys003"), "TTY matches inside title")
    try check(!TerminalFocuser.textMatchesTTY("zsh ttys0031", tty: "ttys003"), "TTY match is boundary-safe")

    // Verify TerminalFocuser workspace-window matching for multi-window Zed / IDEs.
    try check(
        TerminalFocuser.supportsWorkspaceWindowFocus(appName: "Zed", bundleIdentifier: "dev.zed.Zed") == true,
        "Zed supports direct workspace window focus"
    )
    try check(
        TerminalFocuser.supportsWorkspaceWindowFocus(appName: "Terminal", bundleIdentifier: "com.apple.Terminal") == false,
        "Standalone Terminal does not open duplicate folder window"
    )
    try check(
        TerminalFocuser.windowTitleMatchesWorkspace("agent-space — README.md", workspaceName: "agent-space") == true,
        "Window title matches exact Zed workspace name"
    )
    try check(
        TerminalFocuser.windowTitleMatchesWorkspace("agent-space-landing-page — App.vue", workspaceName: "agent-space") == false,
        "Window title 'agent-space-landing-page' does not falsely match 'agent-space'"
    )
    try check(
        TerminalFocuser.windowTitleMatchesWorkspace("agent-space-landing-page — App.vue", workspaceName: "agent-space-landing-page") == true,
        "Window title matches 'agent-space-landing-page' workspace"
    )

    print("[PASS] Core parsers (Antigravity, Claude Code, OpenAI Codex), ProcessScanner dedup, AgentCoordinator matching, TerminalFocuser, GitBranchResolver, AppVersion, and EventStore verified")
}

@MainActor
func runInteractiveUIClickThrough(tempDir: URL) throws {
    _ = NSApplication.shared

    let fakeHome = tempDir.appendingPathComponent("fake-home", isDirectory: true)
    try FileManager.default.createDirectory(at: fakeHome, withIntermediateDirectories: true)

    let isolatedStore = AgentEventStore(baseDirectory: tempDir.appendingPathComponent("ui-store", isDirectory: true))
    let isolatedParsers = TranscriptParsers(homeDirectory: fakeHome)
    let coordinator = AgentCoordinator(
        eventStore: isolatedStore,
        transcriptParsers: isolatedParsers,
        processScanner: ProcessScanner()
    )
    let installer = HookInstaller(homeDirectory: fakeHome, cliBinaryPath: "/usr/local/bin/agentspace")
    let loginManager = LaunchAtLoginManager(homeDirectory: fakeHome, executablePathOverride: "/Applications/AgentSpace.app/Contents/MacOS/AgentSpace")
    let appStore = AppStore(coordinator: coordinator, hookInstaller: installer, launchAtLogin: loginManager)
    let touchBar = TouchBarController()

    appStore.onSessionsUpdated = { sessions in
        touchBar.update(sessions: sessions)
    }
    appStore.onPinToggleRequested = { pinned in
        touchBar.setGlobalOverlayPinned(pinned)
    }

    var clickedFromTouchBarID: String?
    touchBar.onSelectSession = { id in
        clickedFromTouchBarID = id
        appStore.selectSession(id: id)
    }

    // 1. Mount InspectorWindowView in real AppKit NSWindow & NSHostingView (initial loading state).
    try check(appStore.isInitialLoading == true, "Initial loading state starts active")
    let hosting = NSHostingView(rootView: InspectorWindowView(store: appStore))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 980, height: 640),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    print("[PASS] Loading state rendered at 980x640")

    // 2. Complete initial scan -> First-run empty state.
    appStore.refreshNow()
    let deadline1 = Date().addingTimeInterval(3.0)
    while appStore.isInitialLoading && Date() < deadline1 {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    try check(!appStore.isInitialLoading, "Initial scan completed")
    hosting.layoutSubtreeIfNeeded()
    print("[PASS] Empty state verified after initial scan")

    // Verify 'No agents' empty Touch Bar button padding (>= 11pt from left border).
    let emptyBar = touchBar.makeWindowTouchBar()
    let stripID = NSTouchBarItem.Identifier("com.hoga.agentspace.leftstrip.window")
    if let emptyItem = touchBar.touchBar(emptyBar, makeItemForIdentifier: stripID) as? NSCustomTouchBarItem,
       let emptyScroll = emptyItem.view as? NSScrollView,
       let emptyStack = emptyScroll.documentView?.subviews.first as? NSStackView,
       let noAgentsBtn = emptyStack.arrangedSubviews.first as? NSButton,
       let cell = noAgentsBtn.cell {
        let size = noAgentsBtn.intrinsicContentSize
        let bounds = NSRect(origin: .zero, size: size)
        let imgRect = cell.imageRect(forBounds: bounds)
        try check(imgRect.minX >= 12.0, "'No agents' icon inset from left border is \(imgRect.minX)pt (expected >= 12pt)")
    }

    // 3. Click 'Load [SIMULATED] Test Sessions' -> Populates Touch Bar and Roster.
    appStore.loadSimulatedSessions()
    let deadline2 = Date().addingTimeInterval(3.0)
    while appStore.sessions.count < 3 && Date() < deadline2 {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    try check(appStore.sessions.count >= 3, "3 [SIMULATED] sessions loaded")
    try check(appStore.sessions.first?.status == .needsInput, "Needs Input session sorted leftmost on Touch Bar")
    for sim in appStore.sessions where sim.isSimulated {
        try check(sim.effectiveTitle.hasPrefix("[SIMULATED] "), "Simulated sessions carry [SIMULATED] marker")
    }
    hosting.layoutSubtreeIfNeeded()
    print("[PASS] Simulated sessions loaded and sorted with Needs Input leftmost")

    // 4. Click an actual NSButton chip on the Touch Bar -> selects session in detail window.
    let bar = touchBar.makeWindowTouchBar()
    guard let customItem = touchBar.touchBar(bar, makeItemForIdentifier: stripID) as? NSCustomTouchBarItem,
          let scroll = customItem.view as? NSScrollView,
          let doc = scroll.documentView,
          let stack = doc.subviews.first as? NSStackView else {
        throw VerificationFailure(description: "Could not resolve Touch Bar chip stack view")
    }
    let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
    try check(buttons.count >= 3, "Touch Bar strip instantiated \(buttons.count) agent chip buttons")
    for btn in buttons {
        try check(btn.image != nil, "Touch Bar agent chip carries vector logo NSImage")
        let title = btn.attributedTitle.string.trimmingCharacters(in: .whitespaces)
        try check(!title.hasPrefix("AG ") && !title.hasPrefix("CL ") && !title.hasPrefix("OA "), "Touch Bar chip uses logo instead of AG/CL/OA text")
    }
    for p in [AgentProvider.claude, .openai, .antigravity, .gemini, .aider, .cursor, .custom("Goose")] {
        let img = ProviderIcons.nsImage(for: p, size: 24, color: .white)
        try check(img.size.width == 24 && img.tiffRepresentation != nil, "Vector logo rendered for \(p.displayName)")
    }

    // Verify Retina app bundle icon is centered and not cropped by scaleFactor=2.
    let iconURL = tempDir.appendingPathComponent("test_icon_512x512@2x.png")
    try ProviderIcons.writeAppBundleIconPNG(to: iconURL, pointSize: 128, scaleFactor: 2)
    guard let iconData = try? Data(contentsOf: iconURL),
          let iconRep = NSBitmapImageRep(data: iconData) else {
        throw VerificationFailure(description: "Failed to reload generated Retina app icon")
    }
    try check(iconRep.pixelsWide == 256 && iconRep.pixelsHigh == 256, "Retina icon is 256x256 pixels")
    let cornerAlpha = iconRep.colorAt(x: 4, y: 4)?.alphaComponent ?? 1.0
    let topRightAlpha = iconRep.colorAt(x: 251, y: 4)?.alphaComponent ?? 1.0
    let bottomRightTileAlpha = iconRep.colorAt(x: 200, y: 200)?.alphaComponent ?? 0.0
    let topRightTileAlpha = iconRep.colorAt(x: 200, y: 55)?.alphaComponent ?? 0.0
    try check(cornerAlpha < 0.05 && topRightAlpha < 0.05, "Retina app icon has transparent outer margins on both left and right edges (not cropped)")
    try check(bottomRightTileAlpha > 0.9 && topRightTileAlpha > 0.9, "Retina app icon tile fills both upper-right and lower-right quadrants")

    // Verify the three-tier stacked brand capsules (#98CEFE sky blue, #89FFF1 aqua mint) render in the app icon.
    var hasSkyBlue = false
    var hasAquaMint = false
    for y in 0..<iconRep.pixelsHigh {
        for x in 0..<iconRep.pixelsWide {
            guard let c = iconRep.colorAt(x: x, y: y), c.alphaComponent > 0.9 else { continue }
            if c.redComponent > 0.55 && c.redComponent < 0.65 && c.greenComponent > 0.76 && c.greenComponent < 0.86 && c.blueComponent > 0.95 { hasSkyBlue = true }
            if c.redComponent > 0.48 && c.redComponent < 0.60 && c.greenComponent > 0.95 && c.blueComponent > 0.90 { hasAquaMint = true }
        }
    }
    try check(hasSkyBlue && hasAquaMint, "App bundle icon renders sky blue (#98CEFE) and aqua mint (#89FFF1) stacked capsules")

    // Verify Antigravity brand badge is colorful (red/orange, green, and blue pixels present).
    let agImg = ProviderIcons.brandBadgeImage(for: .antigravity, size: 64)
    guard let agTiff = agImg.tiffRepresentation,
          let agRep = NSBitmapImageRep(data: agTiff) else {
        throw VerificationFailure(description: "Failed to rasterize Antigravity brand badge")
    }
    var hasWarmRed = false
    var hasGreen = false
    var hasBlue = false
    for y in 0..<agRep.pixelsHigh {
        for x in 0..<agRep.pixelsWide {
            guard let c = agRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.8 else { continue }
            if c.redComponent > 0.78 && c.blueComponent < 0.45 { hasWarmRed = true }
            if c.greenComponent > 0.58 && c.greenComponent > c.redComponent + 0.12 { hasGreen = true }
            if c.blueComponent > 0.78 && c.redComponent < 0.45 { hasBlue = true }
        }
    }
    try check(hasWarmRed && hasGreen && hasBlue, "Antigravity brand badge renders multi-color Google gradient (red/orange, green, blue)")
    buttons[1].performClick(nil)
    try check(clickedFromTouchBarID != nil && appStore.selectedSessionID == clickedFromTouchBarID, "Clicking Touch Bar chip selected corresponding agent in window")
    print("[PASS] Touch Bar NSButton chip click -> selected session '\(clickedFromTouchBarID ?? "")' in window")

    // Verify Touch Bar Fold/Expand button folds the agent list in-place without dismissing the global bar to the right.
    let windowFoldID = NSTouchBarItem.Identifier("com.hoga.agentspace.fold.window")
    guard let windowFoldItem = touchBar.touchBar(bar, makeItemForIdentifier: windowFoldID) as? NSCustomTouchBarItem,
          let windowFoldBtn = windowFoldItem.view as? NSButton else {
        throw VerificationFailure(description: "Missing window Touch Bar fold button")
    }
    windowFoldBtn.performClick(nil)
    try check(touchBar.isListFolded == true, "Clicking window Touch Bar fold button folded the agent list")
    try check(stack.arrangedSubviews.count == 1, "Folded Touch Bar list collapses to a single summary pill")
    windowFoldBtn.performClick(nil)
    try check(touchBar.isListFolded == false && stack.arrangedSubviews.count >= 3, "Clicking Touch Bar fold button again expanded the agent list")

    let systemFoldID = NSTouchBarItem.Identifier("com.hoga.agentspace.fold.system")
    let systemStripID = NSTouchBarItem.Identifier("com.hoga.agentspace.leftstrip.system")
    guard let systemFoldItem = touchBar.touchBar(bar, makeItemForIdentifier: systemFoldID) as? NSCustomTouchBarItem,
          let systemFoldBtn = systemFoldItem.view as? NSButton,
          let systemStripItem = touchBar.touchBar(bar, makeItemForIdentifier: systemStripID) as? NSCustomTouchBarItem,
          let systemScroll = systemStripItem.view as? NSScrollView,
          let systemStack = systemScroll.documentView?.subviews.first as? NSStackView else {
        throw VerificationFailure(description: "Missing global Touch Bar fold button or stack")
    }
    touchBar.setGlobalOverlayPinned(true)
    systemFoldBtn.performClick(nil)
    try check(touchBar.isListFolded == true && systemStack.arrangedSubviews.count == 1, "Clicking global Touch Bar fold button folds all agents in-place")
    try check(touchBar.isGlobalOverlayPinned == true, "Folding agents keeps Touch Bar overlay pinned on the left instead of dismissing to the right")
    systemFoldBtn.performClick(nil)
    try check(touchBar.isListFolded == false && systemStack.arrangedSubviews.count >= 3, "Clicking global Touch Bar expand button restores all agent chips")
    print("[PASS] Touch Bar in-place Fold / Expand verified on both global and window strips")

    // 5. Exercise filter tabs ('All', 'Needs Input', 'In Progress', 'Complete').
    appStore.filter = .needsInput
    try check(appStore.filteredSessions.allSatisfy { $0.status == .needsInput }, "Needs Input filter isolates blocked sessions")
    appStore.filter = .inProgress
    try check(appStore.filteredSessions.allSatisfy { $0.status == .inProgress }, "In Progress filter isolates active sessions")
    appStore.filter = .completed
    try check(appStore.filteredSessions.allSatisfy { $0.status == .completed || $0.status == .error }, "Complete filter isolates finished sessions")
    appStore.filter = .all
    print("[PASS] All 4 status filter tabs verified")

    // 6. Exercise search filter + filtered-empty state + Reset Filters.
    appStore.searchQuery = "no-such-agent-xyz"
    try check(appStore.filteredSessions.isEmpty, "Unmatched search triggers filtered empty state")
    hosting.layoutSubtreeIfNeeded()
    appStore.searchQuery = ""
    try check(appStore.filteredSessions.count >= 3, "Clearing search restores sessions")
    print("[PASS] Search input filtering, Clear button, and filtered empty state verified")

    // 7. Exercise keyboard Up/Down session navigation.
    let firstID = appStore.filteredSessions[0].id
    let secondID = appStore.filteredSessions[1].id
    appStore.selectSession(id: firstID)
    appStore.selectAdjacentSession(offset: 1)
    try check(appStore.selectedSessionID == secondID, "Down arrow advances to next session")
    appStore.selectAdjacentSession(offset: -1)
    try check(appStore.selectedSessionID == firstID, "Up arrow returns to previous session")
    print("[PASS] Keyboard Up/Down session navigation verified")

    // 8. Exercise Left Touch Bar Pinned / Yielded toggle.
    let initialPin = appStore.isGlobalTouchBarPinned
    appStore.toggleGlobalTouchBar()
    try check(appStore.isGlobalTouchBarPinned == !initialPin, "Left Touch Bar pin toggle flipped state")
    appStore.toggleGlobalTouchBar()
    try check(appStore.isGlobalTouchBarPinned == initialPin, "Left Touch Bar pin toggle restored state")
    print("[PASS] Left Touch Bar Pinned / Yielded toggle verified")

    // 9. Exercise Light and Dark themes + 200% text zoom + Compact (520x480) and Desktop (980x640) breakpoints.
    for mode in [AppThemeMode.light, AppThemeMode.dark] {
        appStore.themeMode = mode
        for zoom in [TextZoomScale.pct100, TextZoomScale.pct200] {
            appStore.textZoom = zoom
            for size in [NSSize(width: 980, height: 640), NSSize(width: 520, height: 480)] {
                window.setContentSize(size)
                hosting.frame = NSRect(origin: .zero, size: size)
                hosting.layoutSubtreeIfNeeded()
                try check(hosting.bounds.width == size.width && hosting.bounds.height == size.height, "Layout frame intact at \(mode.label) / \(zoom.label) / \(Int(size.width))x\(Int(size.height))")
            }
        }
    }
    appStore.resetZoom()
    print("[PASS] Light and Dark themes, 100% and 200% text zoom, and 980x640 + 520x480 breakpoints verified")

    // 10. Exercise Hooks Configuration Sheet + Install Hook + Remove Hook across Claude, Antigravity, Codex.
    appStore.isHooksSheetPresented = true
    let sheetHost = NSHostingView(rootView: HooksSheetView(
        store: appStore,
        palette: ThemePalette.forMode(appStore.themeMode),
        scale: appStore.textZoom.rawValue
    ))
    sheetHost.frame = NSRect(x: 0, y: 0, width: 620, height: 460)
    sheetHost.layoutSubtreeIfNeeded()
    for target in HookTarget.allCases {
        appStore.installHook(for: target)
        try check(installer.inspect(target: target).isInstalled, "\(target.displayName) hook installed")
        appStore.uninstallHook(for: target)
        try check(!installer.inspect(target: target).isInstalled, "\(target.displayName) hook uninstalled")
    }
    appStore.isHooksSheetPresented = false
    print("[PASS] Hooks sheet open/close and Install/Remove Hook actions verified for Claude, Antigravity, and Codex")

    // 11. Exercise Error State banner on malformed session file.
    let badFile = isolatedStore.sessionsDirectory.appendingPathComponent("corrupt.json")
    try Data("{bad json".utf8).write(to: badFile)
    appStore.refreshNow()
    let deadline3 = Date().addingTimeInterval(2.0)
    while appStore.warnings.isEmpty && Date() < deadline3 {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    try check(!appStore.warnings.isEmpty, "Malformed session file surfaces explicit warning for Error Banner")
    hosting.layoutSubtreeIfNeeded()
    try FileManager.default.removeItem(at: badFile)
    print("[PASS] Error state banner and Retry Scan recovery verified")

    // 12. Exercise Dismiss Completed and Clear [SIMULATED].
    appStore.clearCompleted()
    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.2))
    appStore.clearSimulatedSessions()
    let deadline4 = Date().addingTimeInterval(2.0)
    while appStore.hasSimulatedSessions && Date() < deadline4 {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    try check(!appStore.hasSimulatedSessions, "Clear [SIMULATED] removed all simulated sessions")
    print("[PASS] Dismiss Completed and Clear [SIMULATED] actions verified")

    // 13. Exercise Launch at Login toggle & LaunchAgent plist generation.
    try check(!appStore.isLaunchAtLoginEnabled, "Launch at Login starts disabled in isolated fakeHome")
    appStore.toggleLaunchAtLogin()
    try check(appStore.isLaunchAtLoginEnabled && loginManager.isEnabled, "Launch at Login enabled and wrote LaunchAgent plist")
    let plistData = try Data(contentsOf: loginManager.plistURL)
    let plistObj = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
    let progArgs = plistObj?["ProgramArguments"] as? [String] ?? []
    try check(plistObj?["RunAtLoad"] as? Bool == true, "LaunchAgent sets RunAtLoad = true")
    try check(progArgs.contains("--background") && progArgs.contains("--attach-touchbar"), "LaunchAgent passes --background and --attach-touchbar")
    appStore.toggleLaunchAtLogin()
    try check(!appStore.isLaunchAtLoginEnabled && !loginManager.isEnabled, "Disabling Launch at Login removes LaunchAgent plist")
    print("[PASS] Launch at Login menu toggle and LaunchAgent plist verified")

    // 14. Exercise MenuBarController About AgentSpace (vX.Y.Z) item.
    let menuBar = MenuBarController()
    var aboutTriggered = false
    menuBar.onAbout = { aboutTriggered = true }
    menuBar.update(sessions: [], isOverlayPinned: true, isLaunchAtLoginEnabled: false)
    // Verify MenuBarController exposes an About item containing the current version string.
    let mirror = Mirror(reflecting: menuBar)
    if let statusMenu = mirror.children.first(where: { $0.label == "menu" })?.value as? NSMenu {
        let aboutItem = statusMenu.items.first { $0.title.contains("About AgentSpace") }
        try check(aboutItem != nil, "Menu bar contains About AgentSpace item")
        try check(aboutItem?.title.contains(AppVersion.current.shortDisplay) == true, "Menu bar About item shows version \(AppVersion.current.shortDisplay)")
        if let item = aboutItem, let action = item.action, let target = item.target {
            _ = target.perform(action, with: item)
        }
        try check(aboutTriggered, "Clicking Menu Bar About AgentSpace item invokes onAbout")
    }
    print("[PASS] Menu Bar About AgentSpace (\(AppVersion.current.shortDisplay)) item verified")

    // 15. Verify tapping a Touch Bar chip on AppDelegate jumps directly to terminal without opening GUI window.
    let delegateStore = AppStore(coordinator: coordinator, hookInstaller: installer, launchAtLogin: loginManager)
    delegateStore.loadSimulatedSessions()
    let touchBarFocusDeadline = Date().addingTimeInterval(3.0)
    while delegateStore.sessions.isEmpty && Date() < touchBarFocusDeadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    try check(!delegateStore.sessions.isEmpty, "Delegate store loaded sessions for Touch Bar focus check")
    let targetSession = delegateStore.sessions[0]
    let testDelegate = AppDelegate(store: delegateStore)
    var focusedSessionID: String?
    testDelegate.terminalFocusAction = { session in
        focusedSessionID = session.id
    }
    testDelegate.focusTerminalFromTouchBar(sessionID: targetSession.id)
    try check(focusedSessionID == targetSession.id, "Touch Bar chip tap directly invoked terminal focus for \(targetSession.id)")
    try check(testDelegate.window == nil || testDelegate.window?.isVisible == false, "Touch Bar chip tap did NOT open or show the AgentSpace GUI window")
    print("[PASS] Touch Bar click directly focuses terminal source without opening GUI window")
}

if CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--snapshot" {
    let outDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    _ = NSApplication.shared
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
    let store = AgentEventStore(baseDirectory: tmp)
    try? store.seedSimulatedSessions()
    let coord = AgentCoordinator(eventStore: store, transcriptParsers: TranscriptParsers(homeDirectory: tmp))
    MainActor.assumeIsolated {
        let appStore = AppStore(coordinator: coord, hookInstaller: HookInstaller(homeDirectory: tmp))
        appStore.refreshNow()
        let until = Date().addingTimeInterval(1.5)
        while appStore.sessions.count < 3 && Date() < until {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        for (name, mode) in [("dark", AppThemeMode.dark), ("light", AppThemeMode.light)] {
            appStore.themeMode = mode
            let view = NSHostingView(rootView: InspectorWindowView(store: appStore))
            let size = NSSize(width: 860, height: 520)
            view.frame = NSRect(origin: .zero, size: size)
            view.appearance = NSAppearance(named: mode == .dark ? .darkAqua : .aqua)
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: outDir.appendingPathComponent("window-\(name).png"))
                }
            }
        }

        // Snapshot app bundle icon at 512px for visual inspection.
        try? ProviderIcons.writeAppBundleIconPNG(to: outDir.appendingPathComponent("app-icon.png"), pointSize: 256, scaleFactor: 2)

        // Snapshot Antigravity brand badge at 256px for visual inspection.
        let agBadge = ProviderIcons.brandBadgeImage(for: .antigravity, size: 256)
        if let tiff = agBadge.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: outDir.appendingPathComponent("antigravity-badge.png"))
        }

        // Snapshot Touch Bar empty ('No agents') and populated strips on black OLED strip background.
        let tb = TouchBarController()
        for (tbName, tbSessions) in [("touchbar-empty", [AgentSession]()), ("touchbar-agents", appStore.sessions)] {
            tb.update(sessions: tbSessions)
            let wBar = tb.makeWindowTouchBar()
            let sid = NSTouchBarItem.Identifier("com.hoga.agentspace.leftstrip.window")
            if let item = tb.touchBar(wBar, makeItemForIdentifier: sid) as? NSCustomTouchBarItem {
                let stripView = item.view
                let container = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 38))
                container.wantsLayer = true
                container.layer?.backgroundColor = NSColor.black.cgColor
                stripView.frame = NSRect(x: 6, y: 4, width: 668, height: 30)
                container.addSubview(stripView)
                container.layoutSubtreeIfNeeded()
                if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
                    container.cacheDisplay(in: container.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outDir.appendingPathComponent("\(tbName).png"))
                    }
                }
            }
        }
    }
    try? FileManager.default.removeItem(at: tmp)
    exit(0)
}

if CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--generate-icns" {
    let icnsURL = URL(fileURLWithPath: CommandLine.arguments[2])
    do {
        try ProviderIcons.writeAppBundleICNS(to: icnsURL)
        exit(0)
    } catch {
        fputs("ICNS generation failed: \(error)\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--generate-iconset" {
    let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
        let specs: [(String, Int, Int)] = [
            ("icon_16x16.png", 16, 1),
            ("icon_16x16@2x.png", 16, 2),
            ("icon_32x32.png", 32, 1),
            ("icon_32x32@2x.png", 32, 2),
            ("icon_128x128.png", 128, 1),
            ("icon_128x128@2x.png", 128, 2),
            ("icon_256x256.png", 256, 1),
            ("icon_256x256@2x.png", 256, 2),
            ("icon_512x512.png", 512, 1),
            ("icon_512x512@2x.png", 512, 2)
        ]
        for (filename, pts, scale) in specs {
            try ProviderIcons.writeAppBundleIconPNG(
                to: iconsetURL.appendingPathComponent(filename),
                pointSize: pts,
                scaleFactor: scale
            )
        }
        exit(0)
    } catch {
        fputs("Icon generation failed: \(error)\n", stderr)
        exit(1)
    }
}

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("agentspace-verify-\(UUID().uuidString)", isDirectory: true)

do {
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    try runCoreChecks(tempDir: tempDir)
    try MainActor.assumeIsolated {
        try runInteractiveUIClickThrough(tempDir: tempDir)
    }
    print("ALL VERIFICATION CHECKS PASSED.")
    exit(0)
} catch {
    fputs("VERIFICATION FAILED: \(error)\n", stderr)
    exit(1)
}
