// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CielPhoto",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "CielPhoto", path: "Sources/CielPhoto")
    ]
)
