// Passes on what SwiftTerm hands it, and presses Return after it.
final class More: TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) { process.send(data: data); process.send(data: [13]) }
}
