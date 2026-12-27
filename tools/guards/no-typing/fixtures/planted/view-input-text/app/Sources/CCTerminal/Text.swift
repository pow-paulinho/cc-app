// Types a command into the session.
func type(_ view: TerminalView) { view.insertText("ls\n", replacementRange: NSRange(location: NSNotFound, length: 0)) }
