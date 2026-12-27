// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Fixture",
    targets: [
        .target(name: "CCBoardView"),
        .target(name: "CCCoreLink", dependencies: ["CCBoardView"]),
        .target(name: "CCStudioLink", dependencies: ["CCCoreLink"]),
        .executableTarget(name: "CCForMac", dependencies: ["CCCoreLink", "CCStudioLink", "CCBoardView"]),
    ]
)
