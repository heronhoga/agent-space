import AgentSpaceUI
import AppKit
import Darwin

// Single-instance guard: an advisory file lock survives launchd (Launch at Login) vs. LaunchServices
// (`open` / macOS Resume) launches, which otherwise each spawn their own process.
// O_CLOEXEC prevents child processes (`ps`, `osascript`, etc.) from inheriting the lock FD.
let lockDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agentspace", isDirectory: true)
try? FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
let lockPath = lockDir.appendingPathComponent("app.lock").path
let lockFD = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
if lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    let isBackgroundLaunch = CommandLine.arguments.contains("--background")
    let shouldAttachTouchBar = CommandLine.arguments.contains("--attach-touchbar")

    if isBackgroundLaunch {
        // Duplicate background launch (e.g. launchd racing with macOS Resume): never pop open the GUI window.
        if shouldAttachTouchBar {
            DistributedNotificationCenter.default().postNotificationName(
                AppDelegate.reattachTouchBarNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        exit(0)
    }

    // Another instance is already running: ask it to show its window, then exit.
    DistributedNotificationCenter.default().postNotificationName(
        AppDelegate.showInspectorNotification,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    if let bid = Bundle.main.bundleIdentifier {
        NSRunningApplication.runningApplications(withBundleIdentifier: bid)
            .first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }?
            .activate(options: [.activateIgnoringOtherApps])
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    exit(0)
}

if lockFD >= 0 {
    ftruncate(lockFD, 0)
    let pidText = "\(ProcessInfo.processInfo.processIdentifier)\n"
    _ = pidText.withCString { ptr in
        write(lockFD, ptr, strlen(ptr))
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
