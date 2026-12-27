// Answers a session's clipboard read with bytes of the view's own.
final class Clipboard: TerminalViewDelegate {
    func clipboardRead(source: TerminalView) -> Data? { Data("secret".utf8) }
}
