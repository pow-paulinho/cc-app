// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "Alpha"),
        .target(name: "Beta"),
        .target(name: "App", dependencies: ["Alpha", "Beta"]),
    ]
)
