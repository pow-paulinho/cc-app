import CCBoardView
import CCSessions
import Foundation

/// The confirmation sheet's content (CC-29): what the write is, where it goes, and the name
/// the board will record, then where the confirmation is.
public struct WriteSheet: Equatable, Sendable {
    /// 'Approve REQ-7?'
    public let title: String
    /// What confirms it, and that nothing goes before.
    public let lede: String
    /// The board, the action, the target, its fields, the reason, and the name the board records.
    public let facts: [PageFact]
    /// Where the confirmation is, in a line or two: nil while it waits for the person.
    public let status: WriteSheetStatus?
    /// The button that asks for Touch ID, then sends: nil once the write ended.
    public let confirm: String?
    /// Cancel before the write goes; Close once it ended.
    public let cancel: String
    /// Whether the buttons wait: Touch ID is asked, or the write is on its way.
    public let isBusy: Bool
    /// Whether Cancel and Escape do anything now: not while the write is on its way.
    public let canCancel: Bool
    /// What VoiceOver reads as the sheet changes: the status, when there is one.
    public let voiceOver: String
    /// What the person types before confirming: a move's reason, note, branch or evidence
    /// (CC-40). Empty for a decision.
    public var fields: [WriteSheetField] = []
    /// Whether the confirm button asks for Touch ID now: off until the fields say what the
    /// move needs (CC-40).
    public var canConfirm = true
    /// An approval made as a person (CC-37): how long it opens the zone for, one chosen.
    public var timeBoxes: [WriteSheetChoice] = []
    /// A decision made as a person (CC-37): the owner and placeholder checks, before anything is sent.
    public var checks: [WriteSheetCheck] = []
    /// A credential the board made, shown once with Copy (CC-41): nil on every other sheet.
    public var made: WriteSheetMade? = nil
    /// CC-62: what cycle printed, once a close, a send-back or a hand-in (CC-83) ran as cycle: nil
    /// on every other sheet.
    public var printed: WriteSheetPrinted? = nil
    /// The place the sheet closes onto once the write ended (CC-60): the session a start
    /// started. Nil on every other sheet.
    public var opens: WriteSheetOpen? = nil
    /// CC-65: what a session's start runs, Claude Code or Codex, one chosen, while the app names
    /// both. Empty on every other sheet.
    public var engines: [WriteSheetEngine] = []
    /// CC-75: the next step once a new project or repository was made, which the person
    /// chooses: the repository added, or this Mac paired with the board. Nil on every other sheet.
    public var offer: WriteSheetOffer? = nil
}

/// One engine a session's start may run (CC-65): the claude or the codex the app names.
public struct WriteSheetEngine: Equatable, Sendable, Identifiable {
    public let engine: SessionsView.Engine
    /// 'Claude Code', 'Codex'.
    public let text: String
    public let isSelected: Bool
    /// Whether it can be chosen now: while the sheet waits for the person.
    public let isEnabled: Bool
    public let voiceOver: String

    public init(engine: SessionsView.Engine, text: String, isSelected: Bool, isEnabled: Bool, voiceOver: String) {
        self.engine = engine
        self.text = text
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.voiceOver = voiceOver
    }

    public var id: String { engine.rawValue }
}

/// A button of a sheet whose write ended, which closes it and opens a place inside the app
/// (CC-60): 'Open the session'.
public struct WriteSheetOpen: Equatable, Sendable {
    public let text: String
    public let voiceOver: String
    public let place: Place

    public init(text: String, voiceOver: String, place: Place) {
        self.text = text
        self.voiceOver = voiceOver
        self.place = place
    }
}

/// One time box of an approval made as a person (CC-37).
public struct WriteSheetChoice: Equatable, Sendable, Identifiable {
    public let timeBox: BoardWrite.TimeBox
    /// '1 hour', 'Until CC-3 closes'.
    public let text: String
    public let isSelected: Bool
    /// Whether it can be chosen now: while the sheet waits for the person.
    public let isEnabled: Bool
    public let voiceOver: String

    public var id: String { timeBox.rawValue }
}

/// One check of a decision made as a person (CC-37), as the sheet shows it.
public struct WriteSheetCheck: Equatable, Sendable, Identifiable {
    public let tone: WriteSheetStatus.Tone
    /// 'Zone owner', 'Placeholder'.
    public let label: String
    public let text: String

    public var id: String { label }
}

/// A credential the board made, in the sheet that made it (CC-41): its value once, with Copy,
/// and what to do with it. Nothing else shows it, and it goes as the sheet closes.
public struct WriteSheetMade: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// 'Invite ticket', 'Connector URL'; a connector made for a client (CC-82), what to do with
    /// the text, as 'In a terminal, inside the repository, run:'.
    public let label: String
    /// The ticket, or the URL; a connector made for a client, the command or the settings with
    /// the URL in them: what Copy puts on the pasteboard.
    public let value: String
    /// What to do with it, and that it is shown once.
    public let note: String
    /// 'Copy', then 'Copied' once pressed.
    public let copy: String
    /// What VoiceOver reads for the value: what it is, never the secret itself.
    public let voiceOver: String
    /// What VoiceOver reads for Copy (CC-82): 'Copy the command'.
    public let copyVoiceOver: String

    public var description: String { "\(label) redacted" }
    public var debugDescription: String { "WriteSheetMade(\(description))" }
    public var customMirror: Mirror { Mirror(self, children: ["label": label, "value": "redacted", "copy": copy]) }
}

/// What cycle printed, in the sheet of a close, a send-back or a hand-in it ran (CC-62, CC-83):
/// its words as it printed them, which the app shows and does not judge.
public struct WriteSheetPrinted: Equatable, Sendable {
    /// 'What cycle printed'.
    public let label: String
    /// cycle's standard output, then its standard error.
    public let text: String
    /// When cycle printed more than CC shows: that the rest is left out.
    public let note: String?
    /// What VoiceOver reads for it: the label, then the words.
    public let voiceOver: String
}

/// A line under the sheet's facts: what Touch ID did, that the write is on its way, or how it ended.
public struct WriteSheetStatus: Equatable, Sendable {
    public enum Tone: Sendable, Equatable {
        case neutral, busy, success, warning, danger
    }

    public let tone: Tone
    /// The first line: what happened.
    public let text: String
    /// The board's own words, whole, or the core's: under the first line.
    public let detail: String?

    public init(tone: Tone, text: String, detail: String?) {
        self.tone = tone
        self.text = text
        self.detail = detail
    }
}

public enum WriteSheetPresenter {
    /// The words CC uses for what Touch ID asks: Touch ID, or the Mac's password.
    public static let confirmation = "Touch ID or your Mac's password"
    /// The label over the time boxes of an approval made as a person (CC-37).
    public static let timeBoxLabel = "Open for"
    /// The label over the owner and placeholder checks of a decision made as a person (CC-37).
    public static let checksLabel = "Before it is sent"

    /// The sheet for a write in a state. `recorder`: the name the board recorded for this
    /// board's last decision from this Mac, when the app has learned it.
    public static func sheet(_ write: ProposedWrite, recorder: String?, state: WriteConfirmationState) -> WriteSheet {
        // CC-38: a task's write has its own facts and words (TaskWriteSheet.swift); CC-40: a move
        // of a task its own facts, fields and words (TaskMoveSheet.swift); CC-39: a plan's write
        // its own (Plans/PlanWriteSheet.swift); and CC-41's change of an owner's administration
        // its own (AdminSheet.swift); and CC-60's start of a session its own
        // (Sessions/SessionStartSheet.swift).
        guard case .decide(let request, let decision) = write.kind else {
            if case .move = write.kind { return moveSheet(write, recorder: recorder, state: state) }
            if case .plan = write.kind { return planSheet(write, recorder: recorder, state: state) }
            if case .admin = write.kind { return AdminSheetPresenter.sheet(write, state: state) }
            if case .session = write.kind { return SessionStartSheetPresenter.sheet(write, state: state) }
            if case .project = write.kind { return ProjectSheetPresenter.sheet(write, state: state) }  // CC-75
            return taskSheet(write, recorder: recorder, state: state)
        }
        let approve = decision == .approved
        let verb = approve ? "Approve" : "Deny"
        let zone = request.zoneName.map { "\($0) (\(request.zoneId))" } ?? request.zoneId
        let mode = request.mode == .write ? "write" : "read"
        var facts = [
            PageFact(label: "Board", value: write.board.description),
            PageFact(label: "Action", value: approve ? "Approve the access request" : "Deny the access request"),
            PageFact(label: "Request", value: "\(request.id): \(request.taskId) asks to \(mode) in \(zone)"),
        ]
        if let title = request.taskTitle {
            facts.append(PageFact(label: "Task", value: "\(request.taskId) · \(title)"))
        }
        facts.append(PageFact(label: "Reason", value: request.reason.isEmpty ? "None given" : request.reason))
        if !request.alternative.isEmpty {
            facts.append(PageFact(label: "Otherwise", value: request.alternative))
        }
        facts.append(PageFact(label: "Asked by", value: request.requestedBy))
        // A person's decision (CC-37): the zone's owner as the page read it, and who decides.
        if let email = write.decider.email {
            facts.append(PageFact(label: "Zone owner", value: request.zoneOwner ?? "Not read yet"))
            facts.append(PageFact(label: "Decided as", value: "\(email), signed in on this Mac"))
        }
        if approve, write.choosesTimeBox {
            facts.append(PageFact(label: "Open for", value: timeBoxText(write.timeBox, task: request.taskId)))
        } else {
            facts.append(
                approve
                    ? PageFact(label: "Open for", value: "Until \(request.taskId) closes")
                    : PageFact(label: "Decision", value: "\(request.taskId) goes on without \(mode) access to \(request.zoneId)"))
        }
        facts.append(PageFact(label: "Recorded as", value: recorded(recorder, board: write.board, decider: write.decider)))

        let lede = "CC sends this to \(write.board) once, after \(confirmation). Nothing is sent before."
        let failed = write.failedCheck
        let status = status(write, state: state, failed: failed)
        let isOver = state.isOver && state != .cancelled
        let ready = state.kind == .ready
        var sheet = WriteSheet(
            title: "\(verb) \(request.id)?", lede: lede, facts: facts, status: status,
            confirm: isOver || (failed != nil && ready) ? nil : verb,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending,
            canCancel: state != .sending, voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
        if write.choosesTimeBox {
            sheet.timeBoxes = BoardWrite.TimeBox.allCases.map { box in
                let text = timeBoxText(box, task: request.taskId)
                return WriteSheetChoice(
                    timeBox: box, text: text, isSelected: box == write.timeBox, isEnabled: ready,
                    voiceOver: "Open for \(text)\(box == write.timeBox ? ", chosen" : "")")
            }
        }
        sheet.checks = write.checks.map { check in
            let tone: WriteSheetStatus.Tone =
                switch check.result {
                case .passed: .success
                case .failed: .danger
                case .unknown: .neutral
                }
            return WriteSheetCheck(tone: tone, label: check.kind == .owner ? "Zone owner" : "Placeholder", text: check.text)
        }
        return sheet
    }

    /// A time box in words: '1 hour', '4 hours', '8 hours', 'Until CC-3 closes'.
    public static func timeBoxText(_ box: BoardWrite.TimeBox, task: String) -> String {
        switch box {
        case .oneHour: "1 hour"
        case .fourHours: "4 hours"
        case .eightHours: "8 hours"
        case .untilClose: "Until \(task) closes"
        }
    }

    /// The name the board records: the person who paired this Mac with the board. The board's
    /// pairing does not say who that is, so the app knows it only once a decision came back.
    static func recorded(_ recorder: String?, board: BoardName, decider: ProposedWrite.Decider = .pairedMac) -> String {
        if let email = decider.email {
            return "\(email), via mac: you, with your own session"
        }
        guard let recorder else {
            return "Whoever paired this Mac with \(board), via mac. CC does not know their address: the board does not say it when a Mac is paired."
        }
        return "\(recorder), via mac: who paired this Mac with \(board)"
    }

    static func status(_ write: ProposedWrite, state: WriteConfirmationState, failed: DecisionCheck? = nil) -> WriteSheetStatus? {
        let board = write.board.description
        let id = write.request?.id ?? ""
        switch state {
        case .ready(let note):
            // A check failed (CC-37): the board would refuse it, so CC sends nothing.
            if let failed {
                return WriteSheetStatus(tone: .danger, text: "\(board) would refuse this decision, so CC does not send it.", detail: failed.text)
            }
            return note.map { WriteSheetStatus(tone: .warning, text: $0, detail: nil) }
        case .authenticating:
            return WriteSheetStatus(tone: .busy, text: "Waiting for \(confirmation)…", detail: nil)
        case .sending:
            return WriteSheetStatus(tone: .busy, text: "Sending to \(board)…", detail: nil)
        case .done(let recordedBy, _), .changed(let recordedBy):
            let did = write.decision == .approved ? "approved" : "denied"
            let by = recordedBy.map { ", recorded as \($0)" } ?? ""
            return WriteSheetStatus(
                tone: .success, text: "\(board) \(did) \(id)\(by).", detail: "The page shows it after the board's next read.")
        case .refused(let http, let message):
            // A person's session the board no longer takes (CC-37): this Mac is signed out.
            if http == 401, let email = write.decider.email {
                return WriteSheetStatus(
                    tone: .danger, text: "\(board) no longer takes the session of \(email) on this Mac: sign in again to decide.",
                    detail: message)
            }
            return WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            return WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: message)
        // CC-62: cycle's end is a move's, which its own sheet words (TaskMoveWaySheet.swift).
        case .cancelled, .signIn, .made, .ran:
            return nil
        }
    }
}

extension WriteConfirmationState {
    /// The state without what it carries.
    enum Kind: Equatable {
        case ready, authenticating, sending, done, refused, failed, cancelled, signIn
        // CC-41
        case changed, made
        // CC-62
        case ran
    }

    var kind: Kind {
        switch self {
        case .ready: .ready
        case .authenticating: .authenticating
        case .sending: .sending
        case .done: .done
        case .refused: .refused
        case .failed: .failed
        case .cancelled: .cancelled
        case .signIn: .signIn
        case .changed: .changed
        case .made: .made
        case .ran: .ran
        }
    }
}
