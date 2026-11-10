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
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.10.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.2.2")
    ],
    targets: [
        .target(
            name: "JanusCore",
            dependencies: ["Yams"]
        ),
        .executableTarget(
            name: "JanusApp",
            dependencies: [
                "JanusCore",
                .product(name: "Sparkle", package: "Sparkle")
            ]
        ),
        .testTarget(name: "JanusAppTests", dependencies: ["JanusApp"]),
        .testTarget(
            name: "JanusCoreTests",
            dependencies: ["JanusCore"]
        )
    ]
)
