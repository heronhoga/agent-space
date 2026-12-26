import AppKit
import ApplicationServices
import Foundation

public enum TerminalFocuser {
    /// Switches macOS Space / focus to the specific window (when possible) and application
    /// hosting the given agent session.
    ///
    /// - For workspace-aware editors (Zed, VS Code, Cursor, Windsurf, Sublime Text, JetBrains IDEs),
    ///   passes the session's workspace directory to the running editor via `NSWorkspace.open(_:withApplicationAt:)`
    ///   so macOS focuses the exact window hosting that project even across Spaces and without Automation prompts.
    /// - When Accessibility permission is already granted (`AXIsProcessTrusted()`), also raises the
    ///   matching window by title (with boundary-safe matching so `agent-space` never matches
    ///   `agent-space-landing-page`), which also helps multi-window terminal emulators.
    public static func goToTerminal(for session: AgentSession) -> String {
        let candidates = buildAppCandidates(for: session)
        let running = NSWorkspace.shared.runningApplications
        let workspaceDirURL = existingWorkspaceDirectoryURL(for: session.workspacePath)
        let workspaceName = workspaceDirURL?.lastPathComponent ?? session.title

        for candidate in candidates {
            if let app = running.first(where: { app in
                if let bid = app.bundleIdentifier, candidate.bundleIDs.contains(bid) {
                    return true
                }
                if let locName = app.localizedName,
                   locName.caseInsensitiveCompare(candidate.name) == .orderedSame {
                    return true
                }
                if let bundleName = app.bundleURL?.deletingPathExtension().lastPathComponent,
                   bundleName.caseInsensitiveCompare(candidate.name) == .orderedSame {
                    return true
                }
                return false
            }) {
                let displayName = app.localizedName ?? candidate.name
                let focusedSpecificWindow = activateApp(
                    app,
                    appName: displayName,
                    workspaceDirectoryURL: workspaceDirURL,
                    workspaceName: workspaceName,
                    tty: session.tty
                )
                if focusedSpecificWindow, let folderName = workspaceDirURL?.lastPathComponent, !folderName.isEmpty {
                    return "Switched to \(displayName) (\(folderName))"
                }
                return "Switched to \(displayName)"
            }
        }

        return "No matching terminal window is currently running"
    }

    public static func revealWorkspace(_ path: String?) -> Bool {
        guard let path = path, FileManager.default.fileExists(atPath: path) else {
            return false
        }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
        return true
    }

    public static func revealTranscript(_ path: String?) -> Bool {
        guard let path = path, FileManager.default.fileExists(atPath: path) else {
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        return true
    }

    /// Returns true for workspace-based editors where opening an already-open project folder
    /// focuses its existing window (without spawning a duplicate tab/window like a terminal emulator would).
    public static func supportsWorkspaceWindowFocus(appName: String, bundleIdentifier: String?) -> Bool {
        if let bid = bundleIdentifier?.lowercased() {
            let workspaceBundlePrefixes = [
                "dev.zed.",
                "com.microsoft.vscode",
                "com.vscodium",
                "com.todesktop.230313mzl4w4u92",
                "com.exafunction.windsurf",
                "com.sublimetext.",
                "com.jetbrains.",
                "com.google.android.studio",
                "com.panic.nova"
            ]
            if workspaceBundlePrefixes.contains(where: { bid.hasPrefix($0) }) {
                return true
            }
        }

        switch appName.lowercased() {
        case "zed", "zed preview", "zed nightly",
             "visual studio code", "code", "visual studio code - insiders", "code - insiders",
             "vscodium", "codium", "cursor", "windsurf",
             "sublime text", "sublime",
             "intellij idea", "intellij idea ce", "idea",
             "webstorm", "pycharm", "pycharm ce", "goland", "rustrover", "rider",
             "android studio", "fleet", "nova":
            return true
        default:
            return false
        }
    }

    /// Boundary-safe check matching a window title (e.g. `"agent-space — README.md"` or
    /// `"agent-space-landing-page — App.vue"`) against a workspace directory name so
    /// `"agent-space"` does not falsely match `"agent-space-landing-page"`.
    public static func windowTitleMatchesWorkspace(_ windowTitle: String, workspaceName: String) -> Bool {
        let title = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = workspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !target.isEmpty else { return false }

        if title.caseInsensitiveCompare(target) == .orderedSame {
            return true
        }

        // Split on common window-title delimiters first (em-dash, en-dash, slash, pipe, colon, parens, brackets).
        let delimiters = CharacterSet(charactersIn: "—–/|()[]{}:,")
        let segments = title.components(separatedBy: delimiters)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for seg in segments {
            if seg.caseInsensitiveCompare(target) == .orderedSame {
                return true
            }
            // Also check hyphen-delimited title parts like "App.vue - agent-space-landing-page".
            let dashParts = seg.components(separatedBy: " - ")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if dashParts.contains(where: { $0.caseInsensitiveCompare(target) == .orderedSame }) {
                return true
            }
        }

        return false
    }

    private static func existingWorkspaceDirectoryURL(for path: String?) -> URL? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return nil
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static func activateApp(
        _ app: NSRunningApplication,
        appName: String,
        workspaceDirectoryURL: URL?,
        workspaceName: String,
        tty: String?
    ) -> Bool {
        if app.isHidden {
            app.unhide()
        }

        // 1. If Accessibility permission is already granted (no prompt), try raising the exact window.
        let raisedViaAX = raiseMatchingWindowIfAccessible(
            pid: app.processIdentifier,
            workspaceName: workspaceName,
            tty: tty
        )

        // 2. For workspace editors (Zed, VS Code, Cursor, etc.), open the workspace directory in the
        //    already-running editor so it focuses the exact window even across macOS Spaces.
        if let bundleURL = app.bundleURL,
           let workspaceURL = workspaceDirectoryURL,
           supportsWorkspaceWindowFocus(appName: appName, bundleIdentifier: app.bundleIdentifier) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            NSWorkspace.shared.open([workspaceURL], withApplicationAt: bundleURL, configuration: config) { _, _ in }
            app.activate(options: [.activateIgnoringOtherApps])
            return true
        }

        if let bundleURL = app.bundleURL {
            // Opening an already-running app bundle via NSWorkspace behaves like clicking its Dock icon:
            // macOS slides directly to the Desktop / full-screen Space where its window lives.
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in }
        }
        app.activate(options: [.activateIgnoringOtherApps])
        return raisedViaAX
    }

    private static func raiseMatchingWindowIfAccessible(
        pid: pid_t,
        workspaceName: String,
        tty: String?
    ) -> Bool {
        guard AXIsProcessTrusted() else { return false }

        let axApp = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue)
        guard err == .success, let windows = windowsValue as? [AXUIElement], !windows.isEmpty else {
            return false
        }

        var matchedWindow: AXUIElement?
        for win in windows {
            var titleValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleValue) == .success,
                  let title = titleValue as? String,
                  !title.isEmpty else {
                continue
            }
            if windowTitleMatchesWorkspace(title, workspaceName: workspaceName) {
                matchedWindow = win
                break
            }
            if let tty = tty, !tty.isEmpty, title.localizedCaseInsensitiveContains(tty) {
                matchedWindow = win
                break
            }
        }

        guard let targetWindow = matchedWindow else { return false }
        AXUIElementPerformAction(targetWindow, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, targetWindow)
        return true
    }

    private static func knownBundleIDs(for appName: String) -> [String] {
        switch appName.lowercased() {
        case "zed", "zed preview", "zed nightly":
            return ["dev.zed.Zed", "dev.zed.Zed-Preview", "dev.zed.Zed-Nightly", "dev.zed.Zed-Dev"]
        case "visual studio code", "code":
            return ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]
        case "visual studio code - insiders", "code - insiders":
            return ["com.microsoft.VSCodeInsiders", "com.microsoft.VSCode"]
        case "vscodium", "codium":
            return ["com.vscodium", "VSCodium"]
        case "sublime text", "sublime":
            return ["com.sublimetext.4", "com.sublimetext.3", "com.sublimetext.2"]
        case "cursor":
            return ["com.todesktop.230313mzl4w4u92"]
        case "windsurf":
            return ["com.exafunction.windsurf"]
        case "iterm2", "iterm":
            return ["com.googlecode.iterm2"]
        case "terminal":
            return ["com.apple.Terminal"]
        case "ghostty":
            return ["com.mitchellh.ghostty"]
        case "kitty":
            return ["net.kovidgoyal.kitty"]
        case "warp":
            return ["dev.warp.Warp-Stable", "dev.warp.Warp-Preview"]
        case "wezterm":
            return ["com.github.wez.wezterm"]
        case "alacritty":
            return ["org.alacritty"]
        case "hyper":
            return ["co.zeit.hyper"]
        case "tabby":
            return ["org.tabby"]
        case "rio":
            return ["com.raphaelamorim.rio"]
        case "intellij idea", "intellij idea ce", "idea":
            return ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"]
        case "webstorm":
            return ["com.jetbrains.WebStorm"]
        case "pycharm", "pycharm ce":
            return ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce"]
        case "goland":
            return ["com.jetbrains.goland"]
        case "rustrover":
            return ["com.jetbrains.rustrover"]
        case "rider":
            return ["com.jetbrains.rider"]
        case "android studio":
            return ["com.google.android.studio"]
        case "fleet":
            return ["Fleet.app", "com.jetbrains.fleet"]
        case "nova":
            return ["com.panic.Nova"]
        case "xcode":
            return ["com.apple.dt.Xcode"]
        case "antigravity":
            return ["com.google.antigravity", "com.antigravity.app"]
        default:
            return []
        }
    }

    private static func buildAppCandidates(for session: AgentSession) -> [(name: String, bundleIDs: [String])] {
        var list: [(String, [String])] = []
        if let explicit = session.terminalApp, !explicit.isEmpty {
            list.append((explicit, knownBundleIDs(for: explicit)))
        }

        let isAntigravityCLI = session.transcriptPath?.contains("/antigravity-cli/") == true
        if session.provider == .antigravity && !isAntigravityCLI {
            list.append(("Antigravity", knownBundleIDs(for: "Antigravity")))
        }
        if session.provider == .cursor {
            list.append(("Cursor", knownBundleIDs(for: "Cursor")))
        }

        let defaults = [
            "Zed",
            "Visual Studio Code",
            "Visual Studio Code - Insiders",
            "Cursor",
            "Windsurf",
            "Sublime Text",
            "VSCodium",
            "Ghostty",
            "iTerm2",
            "Kitty",
            "Warp",
            "WezTerm",
            "Alacritty",
            "Hyper",
            "Tabby",
            "Rio",
            "Terminal",
            "IntelliJ IDEA",
            "WebStorm",
            "PyCharm",
            "GoLand",
            "RustRover",
            "Android Studio",
            "Nova",
            "Fleet",
            "Xcode"
        ]
        for name in defaults {
            list.append((name, knownBundleIDs(for: name)))
        }
        return list
    }
}
