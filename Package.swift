// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentSpace",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AgentCore", targets: ["AgentCore"]),
        .library(name: "AgentSpaceUI", targets: ["AgentSpaceUI"]),
        .executable(name: "AgentSpace", targets: ["AgentSpace"]),
        .executable(name: "agentspace-cli", targets: ["AgentSpaceCLI"]),
        .executable(name: "agentspace-verify", targets: ["AgentSpaceVerify"])
    ],
    targets: [
        .target(
            name: "AgentCore",
            path: "Sources/AgentCore"
        ),
        .target(
            name: "AgentSpaceUI",
            dependencies: ["AgentCore"],
            path: "Sources/AgentSpaceUI"
        ),
        .executableTarget(
            name: "AgentSpace",
            dependencies: ["AgentCore", "AgentSpaceUI"],
            path: "Sources/AgentSpace"
        ),
        .executableTarget(
            name: "AgentSpaceCLI",
            dependencies: ["AgentCore"],
            path: "Sources/AgentSpaceCLI"
        ),
        .executableTarget(
            name: "AgentSpaceVerify",
            dependencies: ["AgentCore", "AgentSpaceUI"],
            path: "Sources/AgentSpaceVerify"
        )
    ]
)
