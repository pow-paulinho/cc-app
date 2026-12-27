// Writes a status line on the screen, whose query the terminal answers to the session.
func status(_ view: TerminalView) { view.feed(text: "\u{1b}[c") }
