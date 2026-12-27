// Presses Return in the session.
func enter(_ view: TerminalView) { view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
