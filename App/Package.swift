// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "RelayApp",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "RelayApp",
            path: "Sources/RelayApp",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
