// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentWorkforce",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AgentWorkforce", targets: ["AgentWorkforce"])
    ],
    targets: [
        .executableTarget(
            name: "AgentWorkforce",
            path: "Sources/AgentWorkforce"
        ),
        .testTarget(
            name: "AgentWorkforceTests",
            dependencies: ["AgentWorkforce"],
            path: "Tests/AgentWorkforceTests"
        )
    ]
)
