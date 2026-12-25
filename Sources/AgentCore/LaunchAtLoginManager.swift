import Foundation

public final class LaunchAtLoginManager: @unchecked Sendable {
    public static let agentLabel = "com.hoga.agentspace"

    public let homeDirectory: URL
    public let executablePathOverride: String?

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        executablePathOverride: String? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.executablePathOverride = executablePathOverride
    }

    public var launchAgentsDirectory: URL {
        homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    public var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent("\(Self.agentLabel).plist", isDirectory: false)
    }

    public var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public func resolvedExecutablePath() -> String {
        if let override = executablePathOverride, !override.isEmpty {
            return override
        }
        if Bundle.main.bundleURL.pathExtension == "app",
           let execPath = Bundle.main.executableURL?.path,
           FileManager.default.isExecutableFile(atPath: execPath) {
            return execPath
        }
        let systemAppExec = "/Applications/AgentSpace.app/Contents/MacOS/AgentSpace"
        if FileManager.default.isExecutableFile(atPath: systemAppExec) {
            return systemAppExec
        }
        let userAppExec = homeDirectory
            .appendingPathComponent("Applications/AgentSpace.app/Contents/MacOS/AgentSpace")
            .path
        if FileManager.default.isExecutableFile(atPath: userAppExec) {
            return userAppExec
        }
        return Bundle.main.executableURL?.path ?? systemAppExec
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try enable()
        } else {
            try disable()
        }
    }

    public func enable() throws {
        try FileManager.default.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
        let executablePath = resolvedExecutablePath()

        let plist: [String: Any] = [
            "Label": Self.agentLabel,
            "ProgramArguments": [executablePath, "--background", "--attach-touchbar"],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)
    }

    public func disable() throws {
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
    }
}
