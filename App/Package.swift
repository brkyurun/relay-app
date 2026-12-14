// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RelayApp",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "RelayApp", path: "Sources/RelayApp")
    ]
)
