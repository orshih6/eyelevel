// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EyeLevel",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "EyeLevelCore"),
        .executableTarget(name: "EyeLevel", dependencies: ["EyeLevelCore"]),
        .testTarget(name: "EyeLevelCoreTests", dependencies: ["EyeLevelCore"]),
    ]
)
