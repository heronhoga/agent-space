import Foundation

public struct AppVersion: Equatable, Sendable {
    public static let defaultShortVersion = "1.0.1"
    public static let defaultBuildNumber = "1"

    public let shortVersion: String
    public let buildNumber: String

    public init(shortVersion: String, buildNumber: String) {
        self.shortVersion = shortVersion
        self.buildNumber = buildNumber
    }

    public var shortDisplay: String {
        "v\(shortVersion)"
    }

    public var fullDisplay: String {
        "\(shortVersion) (\(buildNumber))"
    }

    public var cliDisplay: String {
        "agentspace \(shortVersion) (build \(buildNumber))"
    }

    public static var current: AppVersion {
        resolve(bundle: .main, executablePath: CommandLine.arguments.first)
    }

    public static func resolve(
        bundle: Bundle = .main,
        executablePath: String? = CommandLine.arguments.first
    ) -> AppVersion {
        if let info = bundle.infoDictionary,
           let parsed = parse(infoDictionary: info) {
            return parsed
        }

        // When the companion CLI runs from inside AgentSpace.app/Contents/MacOS/agentspace
        // (including via a symlink in ~/.local/bin/agentspace), read the enclosing bundle Info.plist.
        if let execPath = executablePath, !execPath.isEmpty {
            let resolvedExec = URL(fileURLWithPath: execPath).resolvingSymlinksInPath()
            let contentsDir = resolvedExec
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let plistURL = contentsDir.appendingPathComponent("Info.plist", isDirectory: false)
            if let data = try? Data(contentsOf: plistURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let parsed = parse(infoDictionary: plist) {
                return parsed
            }
        }

        return AppVersion(shortVersion: defaultShortVersion, buildNumber: defaultBuildNumber)
    }

    public static func parse(infoDictionary: [String: Any]) -> AppVersion? {
        guard let short = (infoDictionary["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !short.isEmpty else {
            return nil
        }
        let build = (infoDictionary["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AppVersion(
            shortVersion: short,
            buildNumber: (build?.isEmpty == false) ? build! : defaultBuildNumber
        )
    }
}
