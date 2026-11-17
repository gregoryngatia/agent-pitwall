// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentHuddle",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HuddleCore", targets: ["HuddleCore"]),
        .executable(name: "AgentHuddle", targets: ["AgentHuddle"]),
        .executable(name: "huddle-check", targets: ["huddle-check"]),
    ],
    targets: [
        .target(
            name: "HuddleCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "AgentHuddle",
            dependencies: ["HuddleCore"],
            resources: [.copy("LobbyWeb")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "huddle-check",
            dependencies: ["HuddleCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
