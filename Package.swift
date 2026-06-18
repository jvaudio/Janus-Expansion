// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Janus",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "JanusCore", targets: ["JanusCore"]),
        .executable(name: "Janus", targets: ["JanusApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.2.2")
    ],
    targets: [
        .target(
            name: "JanusCore",
            dependencies: ["Yams"]
        ),
        .executableTarget(
            name: "JanusApp",
            dependencies: ["JanusCore"]
        ),
        .testTarget(
            name: "JanusCoreTests",
            dependencies: ["JanusCore"]
        )
    ]
)
