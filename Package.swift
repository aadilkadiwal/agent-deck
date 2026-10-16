// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Heydot",
    platforms: [.macOS(.v14)],
    targets: [
        // Everything that reads agents' files or builds `claude` commands. No UI.
        .target(name: "HeydotCore"),
        .executableTarget(name: "Heydot", dependencies: ["HeydotCore"]),
    ]
)
