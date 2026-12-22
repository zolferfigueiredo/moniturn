// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Moniturn",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Moniturn", dependencies: ["VirtualScreens"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Objective-C: macOS's virtual screens are private Objective-C classes.
        .target(name: "VirtualScreens"),
        .testTarget(name: "MoniturnTests", dependencies: ["Moniturn"]),
    ]
)
