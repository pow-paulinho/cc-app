// swift-tools-version: 6.0
//
// CC for Mac. The libraries CCCoreLink and CCTokens are Foundation only, so their tests
// run on macOS and on Linux. CCDesign, which turns the tokens into AppKit and SwiftUI,
// CCForMacUI, which opens screens in windows and keeps the catalog of screens, the menu
// bar app and RenderScreens, which draws the catalog to PNGs, need Apple's frameworks, so
// the manifest declares them on macOS only: `swift test` builds every target it can see,
// and on Linux it must see none that needs Apple's frameworks. RenderScreens is a tool
// for CI and the repository; make-app.sh never puts it in the app.

import PackageDescription

var products: [Product] = [
    .library(name: "CCCoreLink", targets: ["CCCoreLink"]),
    .library(name: "CCTokens", targets: ["CCTokens"]),
]

var targets: [Target] = [
    .target(name: "CCCoreLink"),
    .testTarget(name: "CCCoreLinkTests", dependencies: ["CCCoreLink"]),
    .target(name: "CCTokens"),
    .testTarget(name: "CCTokensTests", dependencies: ["CCTokens"]),
]

#if os(macOS)
products.append(.library(name: "CCDesign", targets: ["CCDesign"]))
products.append(.library(name: "CCForMacUI", targets: ["CCForMacUI"]))
products.append(.executable(name: "CCForMac", targets: ["CCForMac"]))
products.append(.executable(name: "RenderScreens", targets: ["RenderScreens"]))
targets.append(.target(name: "CCDesign", dependencies: ["CCTokens"]))
targets.append(.testTarget(name: "CCDesignTests", dependencies: ["CCDesign", "CCTokens"]))
targets.append(.target(name: "CCForMacUI", dependencies: ["CCDesign", "CCTokens"]))
targets.append(.testTarget(name: "CCForMacUITests", dependencies: ["CCForMacUI", "CCDesign", "CCTokens"]))
targets.append(.executableTarget(name: "CCForMac", dependencies: ["CCCoreLink", "CCDesign", "CCForMacUI"]))
// Never the core: RenderScreens does not link CCCoreLink, so it cannot start one.
targets.append(.executableTarget(name: "RenderScreens", dependencies: ["CCForMacUI", "CCDesign", "CCTokens"]))
#endif

let package = Package(
    name: "CCForMac",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets
)
