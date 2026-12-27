import AppKit
import SwiftTerm
import SwiftUI

// The terminal view's host (CC-61): the attach the core named runs in SwiftTerm's local
// process, and the host passes on only what SwiftTerm hands it, for the person.
@MainActor
final class Host: TerminalViewDelegate {
    let process: LocalProcess
    let view: TerminalView

    init(view: TerminalView, process: LocalProcess) {
        self.view = view
        self.process = process
    }

    func start(_ launch: Launch) {
        process.startProcess(
            executable: launch.program, args: launch.arguments, environment: launch.environment,
            execName: launch.argv0, currentDirectory: launch.directory)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        process.send(data: data)
    }

    func clipboardRead(source: TerminalView) -> Data? { nil }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {}
}

/// What the attach writes, passed on to the screen.
final class Output: LocalProcessDelegate {
    let screen: TerminalFeedSender

    init(screen: TerminalFeedSender) { self.screen = screen }

    func dataReceived(slice: ArraySlice<UInt8>) {
        screen.feed(byteArray: slice)
    }
}

/// Passes the model's changes on to SwiftUI.
final class Observer: ObservableObject {
    func changed() { objectWillChange.send() }
}
