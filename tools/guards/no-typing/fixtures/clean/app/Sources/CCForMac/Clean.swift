import AppKit
import Foundation

// CC's own core says hello too, and the app calls it the core.
private func handshake(_ core: CoreProcess) async throws -> String {
    let hello = try await core.call(Hello.self, Hello.Params(), timeout: .seconds(5))
    return hello.name
}
let request = #"{"id":1,"method":"hello","params":{"protocol":1}}"#

// Words that only look alike: every press and keystroke goes to the flow.
let keystrokes = 0
let screenshot = "screen"
let isSendable = true
let myCGEventPostLater = false
let reads = ["terminal.read", "terminal.list", "machine.list", "terminal.sendable"]
NSWorkspace.shared.open(URL(string: "https://dash.commitcycle.com")!)
