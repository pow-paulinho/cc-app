// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "CCTokens"),
        .target(name: "VirtualDisplay"),
        .target(name: "CCForMacUI", dependencies: ["CCTokens", "VirtualDisplay"]),
    ]
)
