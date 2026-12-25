import AppKit

// The terminal view: the person's own keys go to the session they look at.
let attach = #"{"jsonrpc":"2.0","id":5,"method":"terminal.attach","params":{"terminal":"t1","cols":120,"rows":40}}"#
enum Frame: UInt8 { case data = 0, credit = 1, close = 2, resize = 3, focus = 4, facts = 5, automaticInput = 6 }
final class TerminalView: NSView {
    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
}
