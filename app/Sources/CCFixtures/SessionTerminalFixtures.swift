import CCStudioModel
import Foundation

/// A session's terminal on its page (CC-61), as the catalog draws it: its place showing each of
/// its notices, as the model shows them while no terminal runs in it. Opening, while the core is
/// asked; closing, while it is asked why the attach ended; detached; not listed; herdr-core not
/// running; the terminal ended; the core silent; an attach CC does not run; and herdr-core's
/// attach not started. The page is CC-60's session's place, with claude working in t3. What the
/// catalog draws, and what the tests on Linux read.
public enum SessionTerminalFixtures {
    /// Every state, by name, with the notice the place shows, in the order the catalog draws them.
    public static let all: [(name: String, notice: SessionTerminalNotice)] = [
        ("terminal-opening", .opening),
        ("terminal-closing", .closing),
        ("terminal-detached", .detached),
        ("terminal-not-listed", .notListed),
        ("terminal-herdr-not-running", .herdrNotRunning),
        ("terminal-ended", .terminalEnded),
        ("terminal-core-silent", .coreSilent),
        ("terminal-not-runnable", .notRunnable),
        ("terminal-failed-to-start", .failedToStart),
    ]

    /// The page the terminal is on: CC-60's session's place, claude working in herdr-core's
    /// terminal t3.
    public static var page: StudioState {
        SessionStartFixtures.place(state: "In Progress", sessions: SessionStartFixtures.working, ending: .answered(SessionStartFixtures.started))
    }

    /// A state's notice, by name.
    public static func notice(named name: String) -> SessionTerminalNotice? {
        all.first { $0.name == name }?.notice
    }
}
