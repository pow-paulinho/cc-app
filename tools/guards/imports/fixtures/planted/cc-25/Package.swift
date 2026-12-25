// swift-tools-version: 6.0
//
// The CC-25 break, kept: CCForMacUI is declared on macOS only, so nothing on Linux compiled
// FindView.swift, which named CCIcon without importing CCTokens.

import PackageDescription

var targets: [Target] = [
    .target(name: "CCTokens"),
]

#if os(macOS)
targets.append(.target(name: "CCDesign", dependencies: ["CCTokens"]))
targets.append(.target(name: "CCForMacUI", dependencies: ["CCDesign", "CCTokens"]))
#endif

let package = Package(
    name: "Fixture",
    platforms: [.macOS(.v13)],
    targets: targets
)
