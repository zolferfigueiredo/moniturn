// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Moniturn",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Moniturn", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "MoniturnTests", dependencies: ["Moniturn"]),
    ]
)
