// swift-tools-version: 6.0
//
// CC for Mac. The library, CCCoreLink, is Foundation only, so its tests run on
// macOS and on Linux. The menu bar app needs SwiftUI and AppKit, so the manifest
// declares it on macOS only: `swift test` builds every target it can see, and on
// Linux it must see none that needs Apple's frameworks.

import PackageDescription

var products: [Product] = [
    .library(name: "CCCoreLink", targets: ["CCCoreLink"]),
]

var targets: [Target] = [
    .target(name: "CCCoreLink"),
    .testTarget(name: "CCCoreLinkTests", dependencies: ["CCCoreLink"]),
]

#if os(macOS)
products.append(.executable(name: "CCForMac", targets: ["CCForMac"]))
targets.append(.executableTarget(name: "CCForMac", dependencies: ["CCCoreLink"]))
#endif

let package = Package(
    name: "CCForMac",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
