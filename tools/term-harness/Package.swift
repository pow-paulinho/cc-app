// swift-tools-version: 6.2
//
// The terminal harness of CC-4: a tool of its own, outside app/, so nothing in CC for Mac
// links SwiftTerm or carries a terminal view. It measures SwiftTerm, pinned to one exact
// version, replaying a Claude Code session recorded with macOS's `script -r`, and runs a
// command in its terminal view for CC-8. docs/proofs/terminal.md says what it measures and
// how to run it.
//
// TermHarnessKit is everything that needs no AppKit: it reads the recording, plans the
// replay, runs the cell, DECRQM and mouse checks against SwiftTerm's headless Terminal,
// turns timings into the criteria's numbers and writes the results. It builds and is tested
// on Linux as on macOS. term-harness, the executable, holds the window, the display link,
// the frame timing and the memory reading behind `#if canImport(AppKit)`: only a Mac
// compiles that half. On Linux the executable keeps the subcommands that need no window.
//
// The executable is compiled in the Swift 5 language mode: it meets AppKit and SwiftTerm's
// main-actor views at every turn, and no Linux machine can check that isolation before the
// owner's Mac does, so a mismatch there stays a warning for the Mac to report rather than an
// error that stops the measurement. Its code is written for the Swift 6 rules all the same.

import PackageDescription

let package = Package(
    name: "TermHarness",
    // NSView.displayLink, the display link the frame meter uses, is macOS 14 and later.
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "term-harness", targets: ["term-harness"]),
    ],
    dependencies: [
        // One exact version, so every run measures the same SwiftTerm. pty-bench.sh builds
        // SwiftTerm's own PTY benchmark at this tag too; RepositoryTests keeps them in step.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6"),
    ],
    targets: [
        .target(
            name: "TermHarnessKit",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        .executableTarget(
            name: "term-harness",
            dependencies: [
                "TermHarnessKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TermHarnessKitTests",
            dependencies: [
                "TermHarnessKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ]
        ),
    ]
)
