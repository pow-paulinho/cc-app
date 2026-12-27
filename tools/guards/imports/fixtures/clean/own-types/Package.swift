// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "CCTokens"),
        .testTarget(name: "CCTokensTests", dependencies: ["CCTokens"]),
        .target(name: "CCDesign", dependencies: ["CCTokens"]),
    ]
)
