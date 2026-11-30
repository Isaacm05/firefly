// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Firefly",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Firefly", path: "Sources/Firefly")
    ]
)
