import Foundation

/// The pairing view's content in one state: every word it shows, and every button it
/// offers, with whether each can be pressed now. The view lays it out; it decides nothing.
public struct PairingScreen: Equatable, Sendable {
    /// What a notice is about, which sets its colour and its icon.
    public enum Tone: String, Sendable {
        case success, warning, danger, info
    }

    /// A toned message: what happened, then what it means and what to do.
    public struct Notice: Equatable, Sendable {
        public let tone: Tone
        public let title: String
        public let detail: String

        /// Whether a screen reader is to hear it as an alert: failures only.
        public var isAlert: Bool { tone == .danger }
    }

    /// The board's field.
    public struct Field: Equatable, Sendable {
        public let label: String
        public let placeholder: String
        /// The format, said before the person asks for a code.
        public let hint: String
        /// What is wrong with what was typed, and how to put it right.
        public let error: String?
        public let isEnabled: Bool
    }

    /// The code the board gave, and what to do with it.
    public struct Code: Equatable, Sendable {
        public let code: String
        /// The code as a screen reader is to say it: one character at a time.
        public let spoken: String
        public let timeLeft: String
        public let steps: [String]
    }

    /// How a button looks and which key presses it: one primary, which Return presses; a
    /// destructive one, which nothing presses but a click; cancel, which Escape presses.
    public enum Role: String, Sendable {
        case primary, secondary, destructive, cancel
    }

    /// A button.
    public struct Action: Equatable, Sendable, Identifiable {
        public let operation: PairingOperation
        public let label: String
        public let role: Role
        /// False where pressing it could only fail, as when no core runs.
        public let enabled: Bool
        /// Its work is under way: it keeps its look, shows a spinner and does nothing.
        public let busy: Bool
        /// Where it goes, when it opens a place: Open Machines, in the Studio (CC-41).
        public var place: Place? = nil
        /// What it does before it does it, under the buttons: 'Opens dash.commitcycle.com
        /// in your browser', for a button that leaves the app.
        public var hint: String? = nil

        public var id: PairingOperation { operation }
    }

    public let title: String
    public let lede: String
    /// The notices, the most pressing first.
    public let notices: [Notice]
    public let field: Field?
    public let code: Code?
    /// Work under way that no button shows: shown with a spinner.
    public let progress: String?
    public let actions: [Action]
    /// What a screen reader says as the view comes to this state, if anything.
    public let announcement: String?

    /// Whether the announcement is a failure's, which a screen reader hears as an alert.
    /// Progress and results are statuses.
    public var announcesAFailure: Bool {
        guard let announcement, let notice = notices.last else { return false }
        return notice.isAlert && announcement.hasPrefix(notice.title)
    }
}

/// Turns a pairing's phase into its screen. Foundation only, so that the words of every
/// state are tested on Linux.
public enum PairingPresenter {
    public static let pairTitle = "Pair a board"
    /// A page's lede is one sentence of at most 78 characters, the design system's measure:
    /// the page gives it the window's width, so a longer one would run past the measure in a
    /// wide window. Every state's lede is held to it.
    static let pairLede = "This Mac reads a board with a key of its own, which CC keeps in the Keychain."

    /// The screen for a phase, with what the person typed, whether a core runs, and the time
    /// now, for the minutes the code has left. `signedIn`: whether a person is signed in to CC
    /// on this Mac, who can confirm the code in the app (CC-41); `console`: the console, which
    /// the words name where the person types the code without signing in.
    public static func screen(
        phase: PairingPhase, boardText: String, core: CoreAvailability, now: Date, console: StudioLinks? = nil,
        signedIn: Bool = false
    ) -> PairingScreen {
        var notices: [PairingScreen.Notice] = []
        let coreRuns = core == .running
        if case .notRunning(let reason) = core {
            notices.append(
                .init(
                    tone: .danger, title: "CC's core is not running.",
                    detail: "\(sentence(reason)) Nothing can be paired or unpaired until it runs: quit CC and open it again."))
        }
        let typed = boardText.trimmingCharacters(in: .whitespacesAndNewlines)

        /// Ask for a code, or, for a one-time link pasted in the field, Pair with the link (CC-36).
        func ask(_ label: String, busy: Bool = false, role: PairingScreen.Role = .primary) -> PairingScreen.Action {
            if !busy, InviteTicket.looksLikeOne(typed) {
                return .init(operation: .pairWithLink, label: pairWithLink, role: role, enabled: coreRuns, busy: false)
            }
            return .init(operation: .askForCode, label: label, role: role, enabled: coreRuns && !typed.isEmpty, busy: busy)
        }
        /// Confirm the code: the person signed in confirms it in the app, through the
        /// confirmation sheet, behind Touch ID (CC-41).
        func confirmCode() -> PairingScreen.Action {
            .init(
                operation: .confirmCode, label: "Confirm the code", role: .primary, enabled: coreRuns, busy: false,
                hint: confirmHint)
        }
        /// Open Machines: the board's machines in the Studio, where an owner revokes one (CC-41).
        func openMachines(_ board: BoardName) -> PairingScreen.Action {
            .init(
                operation: .openMachines, label: "Open Machines", role: .primary, enabled: true, busy: false,
                place: .machines(board), hint: "Opens the board's machines in the Studio")
        }
        let consoleName = console.map { "the console at \($0.host)" } ?? "the console"
        func field(error: String? = nil, enabled: Bool = true) -> PairingScreen.Field {
            .init(
                label: "Board", placeholder: "tenant/repo",
                hint: "Its tenant and repository, with a slash between them, as the console shows the board, "
                    + "or the one-time link From the board gives.",
                error: error, isEnabled: enabled)
        }
        func pairing(
            lede: String = pairLede, notice: PairingScreen.Notice? = nil, field: PairingScreen.Field? = nil,
            code: PairingScreen.Code? = nil, progress: String? = nil, actions: [PairingScreen.Action],
            announcement: String? = nil
        ) -> PairingScreen {
            let all = notices + (notice.map { [$0] } ?? [])
            return PairingScreen(
                title: pairTitle, lede: lede, notices: all, field: field, code: code, progress: progress, actions: actions,
                announcement: announcement ?? all.last.map { "\($0.title) \($0.detail)" })
        }
        func unpairing(
            _ board: BoardName, notice: PairingScreen.Notice? = nil, busy: Bool = false, done: Bool = false
        ) -> PairingScreen {
            let all = notices + (notice.map { [$0] } ?? [])
            let actions: [PairingScreen.Action] =
                done
                ? [
                    .init(operation: .close, label: "Close", role: .primary, enabled: true, busy: false),
                    .init(operation: .pairAnother, label: "Pair a board", role: .secondary, enabled: true, busy: false),
                ]
                : busy
                    // The revoke is on its way, and cannot be taken back: no Cancel.
                    ? [.init(operation: .unpair, label: "Unpairing…", role: .destructive, enabled: coreRuns, busy: true)]
                    : [
                        .init(operation: .unpair, label: "Unpair", role: .destructive, enabled: coreRuns, busy: false),
                        .init(operation: .keepPaired, label: "Cancel", role: .cancel, enabled: true, busy: false),
                    ]
            return PairingScreen(
                title: done ? "\(board) is unpaired" : "Unpair \(board)?",
                lede: done
                    ? "The board revoked this Mac's key, and the Keychain no longer holds it."
                    : "The board revokes this Mac's key, and CC deletes it from the Keychain.",
                notices: all, field: nil, code: nil, progress: nil, actions: actions,
                announcement: all.last.map { "\($0.title) \($0.detail)" }
                    ?? (done ? "\(board) is unpaired. The board revoked this Mac's key." : nil))
        }

        switch phase {
        case .empty:
            return pairing(field: field(), actions: [ask("Ask for a code")])

        case .invalidBoard(let text):
            return pairing(field: field(error: invalidBoard(text)), actions: [ask("Ask for a code")])

        case .boardLimit(let board):
            return pairing(
                notice: .init(
                    tone: .warning, title: "This Mac holds keys for \(PairingPhase.maxBoards) boards.",
                    detail: "That is the most CC reads: unpair one in CC's menu, then ask for a code for \(board)."),
                field: field(), actions: [ask("Ask for a code")])

        case .asking:
            return pairing(field: field(enabled: false), actions: [ask("Asking for a code…", busy: true)])

        case .noCode(let board, let message):
            return pairing(
                notice: .init(tone: .danger, title: "No code from \(board).", detail: sentence(message)), field: field(),
                actions: [ask("Ask for a code")])

        case .waiting(let board, let code, let expiresAt, _, _):
            // CC-41: the person signed in confirms the code here; signed out, nothing here can.
            let cancel = PairingScreen.Action(operation: .cancelPairing, label: "Cancel", role: .cancel, enabled: true, busy: false)
            let time = timeLeft(until: expiresAt, now: now)
            guard signedIn else {
                return pairing(
                    lede: "Sign in to confirm this code, and \(board) hands this Mac a key.",
                    code: .init(
                        code: code, spoken: spoken(code), timeLeft: time,
                        steps: [
                            "Sign in to CC on this Mac, from \(AccountPresenter.menuSignIn) in CC's menu, to confirm the code here.",
                            // CC-75: signed out, CC cannot confirm a code on this Mac, and the console can.
                            "Signed out, CC cannot confirm it on this Mac: \(consoleName) can. There, open Settings › Connect a machine for \(board), choose From an editor, type the code, and press Connect.",
                            "This Mac says Paired as soon as the key is in its Keychain.",
                        ]),
                    progress: "Asking \(board) every 2 seconds whether the code was confirmed.",
                    actions: [cancel],
                    announcement: "\(board) gave the code \(spoken(code)). Sign in to confirm it.")
            }
            return pairing(
                lede: "Confirm this code, and \(board) hands this Mac a key.",
                code: .init(
                    code: code, spoken: spoken(code), timeLeft: time,
                    steps: [
                        "Press Confirm the code: CC shows what it sends to \(board).",
                        "Confirm it with Touch ID or your password, and CC sends it once, as you.",
                        "This Mac says Paired as soon as the key is in its Keychain.",
                    ]),
                progress: "Asking \(board) every 2 seconds whether the code was confirmed.",
                actions: [confirmCode(), cancel],
                announcement: "\(board) gave the code \(spoken(code)). Confirm it.")

        case .canceling:
            // The code is taken back. A poll on its way may still bring the key, which is
            // then stored and shown: nothing else can be done until the core says.
            return pairing(
                field: field(enabled: false),
                actions: [.init(operation: .cancelPairing, label: "Canceling…", role: .cancel, enabled: true, busy: true)])

        case .storing(let board, _):
            return pairing(
                progress: "Storing the key from \(board) in this Mac's Keychain…",
                actions: [.init(operation: .close, label: "Close", role: .primary, enabled: true, busy: false)],
                announcement: "Storing the key from \(board) in this Mac's Keychain.")

        case .paired(let board, let typed, let replaced, let unread):
            var detail = keyKept(unread)
            if typed != board {
                detail = "The console paired this Mac with \(board), the board it had open, rather than \(typed). " + detail
            }
            if replaced == 1 {
                detail += " The board revoked the older key this Mac held."
            } else if replaced > 1 {
                detail += " The board revoked the \(replaced) older keys this Mac held."
            }
            return pairing(
                notice: .init(tone: unread == nil ? .success : .warning, title: "Paired with \(board).", detail: detail),
                actions: [
                    .init(operation: .close, label: "Close", role: .primary, enabled: true, busy: false),
                    .init(operation: .pairAnother, label: "Pair another board", role: .secondary, enabled: true, busy: false),
                ])

        case .revokingOld(let board, _, let unread):
            return pairing(
                notice: .init(tone: unread == nil ? .success : .warning, title: "Paired with \(board).", detail: keyKept(unread)),
                progress: "Revoking the older key this Mac held for \(board)…",
                actions: [.init(operation: .close, label: "Close", role: .primary, enabled: true, busy: false)])

        case .oldKeyLive(let board, _, let message, let unread):
            // Revoking it again hands the core the boards first, when it did not take them.
            let detail =
                if let unread {
                    "The new key is in this Mac's Keychain, but CC does not read the board with it yet: \(sentence(unread)) "
                        + "The board did not revoke the key this Mac held before. \(sentence(message)) "
                        + "The Keychain keeps both until the board revokes the older one: revoke it again, which hands CC the new key first, "
                        + "or revoke the older machine under Machines."
                } else {
                    "This Mac reads the board with its new key, and the board did not revoke the one this Mac held before. \(sentence(message)) "
                        + "The Keychain keeps both until the board revokes the older one: revoke it again, or revoke the older machine under Machines."
                }
            return pairing(
                notice: .init(tone: .warning, title: "The older key still opens \(board).", detail: detail),
                actions: [
                    .init(operation: .revokeOldKeys, label: "Revoke the older key", role: .primary, enabled: coreRuns, busy: false),
                    .init(operation: .close, label: "Close", role: .secondary, enabled: true, busy: false),
                    .init(operation: .pairAnother, label: "Pair another board", role: .secondary, enabled: true, busy: false),
                ])

        case .gone(_, let message):
            return pairing(
                notice: .init(tone: .info, title: "That code can no longer be used.", detail: sentence(message)), field: field(),
                actions: [ask("Ask for a new code")])

        case .lost(let board, let loss, let label):
            let revoke = "open Machines for \(board) and revoke “\(label)”, then ask for a new code."
            let detail: String =
                switch loss {
                case .answerLost(let message):
                    "\(board) made a key for this Mac, and the answer carrying it was lost."
                        + (message.isEmpty ? "" : " The board says: “\(sentence(message))”")
                        + " That key still opens the board: \(revoke)"
                case .coreStopped:
                    "CC's core stopped while it waited for the key, and anything the board handed it went with it. "
                        + "If Machines lists “\(label)” for \(board), revoke it there, then ask for a new code."
                case .notStored(let message):
                    "\(sentence(message)) The key still opens \(board): \(revoke)"
                case .unconfirmed(let message):
                    "\(sentence(message)) If Machines lists “\(label)” for \(board), revoke it there, then ask for a new code."
                }
            let title =
                switch loss {
                case .answerLost, .coreStopped: "The key never reached this Mac."
                case .notStored: "This Mac did not keep the key."
                case .unconfirmed: "The key may never have reached this Mac."
                }
            return pairing(
                notice: .init(tone: .danger, title: title, detail: detail),
                actions: [
                    openMachines(board),
                    ask("Ask for a new code", role: .secondary),
                    .init(operation: .pairAnother, label: "Pair another board", role: .secondary, enabled: true, busy: false),
                ])

        case .failed(_, let message):
            return pairing(
                notice: .init(tone: .danger, title: "The pairing stopped.", detail: sentence(message)), field: field(),
                actions: [ask("Ask for a new code")])

        case .confirmUnpair(let board):
            return unpairing(board)

        case .unpairing(let board):
            return unpairing(board, busy: true)

        case .unpairFailed(let board, let message):
            return unpairing(
                board,
                notice: .init(
                    tone: .danger, title: "\(board) is still paired.",
                    detail: "The board did not revoke this Mac's key, so the Keychain keeps it. \(sentence(message))"))

        case .unpaired(let board):
            return unpairing(board, done: true)

        case .collecting:
            return pairing(
                lede: "CC collects the key the one-time link holds, and keeps it in the Keychain.",
                progress: "Collecting the key the link holds…",
                actions: [.init(operation: .close, label: "Close", role: .primary, enabled: true, busy: false)],
                announcement: "Collecting the key the link holds.")

        case .ticketRefused(let message, let used):
            let title = used ? "That link can no longer be used." : "The link gave no key."
            return pairing(
                notice: .init(tone: used ? .info : .danger, title: title, detail: "\(sentence(message)) \(newLink)"),
                field: field(), actions: [ask("Ask for a code")])

        case .ticketLost(let loss):
            // CC-41: no console link any more. CC-75: the board's Machines page in the Studio, where an
            // owner revokes a machine, says it; on this Mac only once it is paired with the board.
            let revoke =
                "If the board the link was for lists “\(PairingPhase.linkedMachine)” under Machines, an owner revokes it on the "
                + "board's Machines page in CC: on this Mac once it is paired with the board, or on another Mac that is. "
                + "Then pair again, with a code or a new link."
            let detail: String =
                switch loss {
                case .answerLost(let message):
                    "The board made a key for this Mac, and the answer carrying it was lost."
                        + (message.isEmpty ? "" : " The board says: “\(sentence(message))”") + " That key still opens the board. \(revoke)"
                case .coreStopped:
                    "CC's core stopped while it collected the key, and anything the board handed it went with it. \(revoke)"
                case .notStored(let message):
                    "\(sentence(message)) The key still opens the board. \(revoke)"
                case .unconfirmed(let message):
                    "\(sentence(message)) \(revoke)"
                }
            let title =
                switch loss {
                case .answerLost, .coreStopped: "The key never reached this Mac."
                case .notStored: "This Mac did not keep the key."
                case .unconfirmed: "The key may never have reached this Mac."
                }
            return pairing(
                notice: .init(tone: .danger, title: title, detail: detail),
                actions: [.init(operation: .pairAnother, label: "Pair a board", role: .primary, enabled: true, busy: false)])
        }
    }

    /// The button that pairs with a one-time link pasted in the field (CC-36).
    static let pairWithLink = "Pair with the link"

    /// Where a new one-time link comes from: an owner makes one in CC (CC-41), or a code does
    /// without one (CC-75).
    static let newLink = "An owner of the board makes a new link on its Machines page in CC, with Make an invite ticket. Or ask for a code instead."

    /// Where a paired board's key is: in the Keychain, and with the core, unless the core did
    /// not take the boards again, as its words say.
    static func keyKept(_ unread: String?) -> String {
        guard let unread else { return "Its key is in this Mac's Keychain, and CC reads the board with it." }
        return "Its key is in this Mac's Keychain, but CC does not read the board with it yet: \(sentence(unread)) "
            + "Quit CC and open it again."
    }

    /// What Confirm the code does before it does it (CC-41).
    static let confirmHint = "Shows what CC sends, then asks for Touch ID or your password"

    /// The time an ISO 8601 answer names, with or without fractions of a second.
    public static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// The whole minutes a code has left, rounded down: what a person can count on.
    static func timeLeft(until end: Date, now: Date) -> String {
        let seconds = end.timeIntervalSince(now)
        if seconds <= 0 { return "The code has expired" }
        let minutes = Int(seconds / 60)
        switch minutes {
        case 0: return "Less than a minute left"
        case 1: return "1 minute left"
        default: return "\(minutes) minutes left"
        }
    }

    /// What is wrong with a name that is not a board's, and how to write one. A one-time link
    /// that is not whole is never shown back: it opens the board for ten minutes.
    static func invalidBoard(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if InviteTicket.looksLikeOne(trimmed) {
            // CC-75: the link comes from CC's invite ticket as from the console's line.
            return "That is not the whole one-time link. Copy it again, whole, from where it was shown."
        }
        let fix = "Type its tenant and repository with a slash between them, as in pow/cc-app."
        guard !trimmed.isEmpty else { return "Name the board first. \(fix)" }
        let shown = trimmed.count > 40 ? "\(trimmed.prefix(40))…" : trimmed
        return "“\(shown)” is not a board's name. \(fix)"
    }

    /// A code as a screen reader is to say it: "K X 7 P, M 3 Q H".
    static func spoken(_ code: String) -> String {
        code.split(separator: "-").map { $0.map(String.init).joined(separator: " ") }.joined(separator: ", ")
    }

    /// A message as the end of a sentence: it ends with a full stop.
    static func sentence(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return "" }
        return ".!?…".contains(last) ? trimmed : trimmed + "."
    }
}
