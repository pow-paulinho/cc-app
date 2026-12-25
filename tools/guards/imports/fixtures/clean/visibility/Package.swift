// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "Model"),
        .testTarget(name: "ModelTests", dependencies: ["Model"]),
        .target(name: "App", dependencies: ["Model"]),
    ]
)
