// swift-tools-version: 6.0
//
// CC for Mac. The libraries CCBoardView, CCCoreLink, CCTokens, CCStudioModel, CCFixtures
// and CCPairing are Foundation only, so their tests run on macOS and on Linux: CCBoardView
// holds a board's view and a page's as the core gives them, data only; CCSessions (CC-52), also
// Foundation only, holds this Mac's Claude Code sessions as the core gives them; CCStudioModel holds
// the screens' states and the words they show, and links no core; CCFixtures holds the
// catalog's fixture data; CCPairing pairs this Mac with a board through the core, and links
// the Studio to the core's board reader. CCDesign, which
// turns the tokens into AppKit and SwiftUI,
// CCForMacUI, which opens screens in windows and keeps the catalog of screens, the menu
// bar app and RenderScreens, which draws the catalog to PNGs, need Apple's frameworks, so
// the manifest declares them on macOS only: `swift test` builds every target it can see,
// and on Linux it must see none that needs Apple's frameworks. RenderScreens is a tool
// for CI and the repository, and so is VirtualDisplay, the display it draws on;
// make-app.sh builds only CCForMac, and never puts either in the app.
//
// CC-61: CCTerminal, a session's terminal in the app, runs the attach the core names in
// SwiftTerm, pinned to one exact version, as CC-4's harness measured it. CCForMacUI shows it on
// a session's page, and the catalog draws its words, which start nothing. It is declared on
// macOS only, and only it uses SwiftTerm's product; the package is a dependency on every
// platform all the same, so that Package.resolved is the same file on macOS and on Linux.
// Linux resolves SwiftTerm and builds none of its library: SwiftPM compiles only the
// plugins of the packages it resolves, SwiftTerm's build plugin and its tool among them.
// Package.resolved's originHash is this file's SHA-256, so a change here resolves again.

import PackageDescription

var products: [Product] = [
    .library(name: "CCBoardView", targets: ["CCBoardView"]),
    .library(name: "CCCoreLink", targets: ["CCCoreLink"]),
    .library(name: "CCTokens", targets: ["CCTokens"]),
    .library(name: "CCStudioModel", targets: ["CCStudioModel"]),
    .library(name: "CCPairing", targets: ["CCPairing"]),
    .library(name: "CCSessions", targets: ["CCSessions"]),
]

var targets: [Target] = [
    .target(name: "CCBoardView"),
    .target(name: "CCCoreLink", dependencies: ["CCBoardView", "CCSessions"]),
    .testTarget(name: "CCCoreLinkTests", dependencies: ["CCCoreLink"]),
    .target(name: "CCTokens"),
    .testTarget(name: "CCTokensTests", dependencies: ["CCTokens"]),
    // The onboarding's copy, Onboarding.strings, which OnboardingCopy reads. A bundled app
    // reads the copy make-app.sh puts in its own Resources instead.
    // CC-57: it holds this Mac's sessions too, and hands their types on (@_exported).
    .target(name: "CCStudioModel", dependencies: ["CCBoardView", "CCSessions"], resources: [.copy("Resources/Onboarding.strings")]),
    // The catalog's fixture data, Foundation only: the pictures draw it on macOS, and the
    // link test runs every presenter over it on Linux.
    .target(name: "CCFixtures", dependencies: ["CCStudioModel", "CCBoardView"]),
    .testTarget(name: "CCStudioModelTests", dependencies: ["CCStudioModel", "CCBoardView", "CCFixtures"]),
    .target(name: "CCPairing", dependencies: ["CCCoreLink", "CCStudioModel", "CCBoardView"]),
    .testTarget(name: "CCPairingTests", dependencies: ["CCPairing", "CCStudioModel", "CCCoreLink", "CCFixtures", "CCBoardView"]),
    // CC-52: this Mac's Claude Code sessions, as the core gives them. Data only.
    .target(name: "CCSessions"),
    .testTarget(name: "CCSessionsTests", dependencies: ["CCSessions"]),
]

#if os(macOS)
products.append(.library(name: "CCDesign", targets: ["CCDesign"]))
products.append(.library(name: "CCForMacUI", targets: ["CCForMacUI"]))
products.append(.executable(name: "CCForMac", targets: ["CCForMac"]))
products.append(.executable(name: "RenderScreens", targets: ["RenderScreens"]))
targets.append(.target(name: "CCDesign", dependencies: ["CCTokens"]))
targets.append(.testTarget(name: "CCDesignTests", dependencies: ["CCDesign", "CCTokens"]))
// CC-61: with a session's terminal on its page.
targets.append(
    .target(name: "CCForMacUI", dependencies: ["CCDesign", "CCTokens", "CCStudioModel", "CCBoardView", "CCFixtures", "CCTerminal"]))
targets.append(
    .testTarget(
        name: "CCForMacUITests",
        dependencies: [
            "CCForMacUI", "CCDesign", "CCTokens", "CCStudioModel", "CCPairing", "CCCoreLink", "CCBoardView", "CCFixtures",
        ]))
targets.append(
    .executableTarget(
        name: "CCForMac", dependencies: ["CCCoreLink", "CCDesign", "CCForMacUI", "CCStudioModel", "CCPairing"]))
// CC-61: a session's terminal, SwiftTerm's view running the attach the core names. Never the
// core: it is handed the attach, and links no CCCoreLink.
targets.append(
    .target(
        name: "CCTerminal",
        dependencies: [
            "CCStudioModel", "CCSessions", "CCDesign", "CCTokens", .product(name: "SwiftTerm", package: "SwiftTerm"),
        ]))
// RenderScreens' own display: a virtual one at 2x, made with CoreGraphics' private
// CGVirtualDisplay, whose interface Objective-C declares. Only RenderScreens links it.
targets.append(.target(name: "VirtualDisplay", linkerSettings: [.linkedFramework("CoreGraphics")]))
// Never the core: RenderScreens does not link CCCoreLink, so it cannot start one.
targets.append(
    .executableTarget(name: "RenderScreens", dependencies: ["CCForMacUI", "CCDesign", "CCTokens", "VirtualDisplay"]))
#endif

let package = Package(
    name: "CCForMac",
    platforms: [.macOS(.v13)],
    products: products,
    dependencies: [
        // CC-61: one exact version, the one CC-4's harness measured (tools/term-harness).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")
    ],
    targets: targets
)
