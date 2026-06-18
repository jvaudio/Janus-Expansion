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
    targets: [
        .target(name: "JanusCore"),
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
