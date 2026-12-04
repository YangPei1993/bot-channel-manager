// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WeComBotManager",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WeComBotManager"),
        .testTarget(name: "RequestLogTests", dependencies: ["WeComBotManager"], path: "Tests/RequestLogTests")
    ]
)
