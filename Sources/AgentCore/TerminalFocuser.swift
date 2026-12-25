import AppKit
import Foundation

public enum TerminalFocuser {
    /// Switches macOS Space / focus to the terminal or IDE application hosting the given session.
    /// Uses NSWorkspace openApplication + NSRunningApplication activate (no AppleScript / Automation prompt).
    public static func goToTerminal(for session: AgentSession) -> String {
        let candidates = buildAppCandidates(for: session)
        let running = NSWorkspace.shared.runningApplications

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
                activateAcrossSpaces(app)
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

    private static func activateAcrossSpaces(_ app: NSRunningApplication) {
        if app.isHidden {
            app.unhide()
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
