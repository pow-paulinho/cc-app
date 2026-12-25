// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "Model"),
        .target(name: "Other"),
        .testTarget(name: "ModelTests", dependencies: ["Model", "Other"]),
    ]
)
