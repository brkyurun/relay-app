// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NotifSpike",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "NotifSpike", path: "Sources/NotifSpike")
    ]
)
