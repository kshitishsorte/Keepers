// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Keepers",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KeepersCore"),
        .executableTarget(name: "Keepers", dependencies: ["KeepersCore"]),
        .executableTarget(name: "CoreCheck", dependencies: ["KeepersCore"]),
    ]
)
