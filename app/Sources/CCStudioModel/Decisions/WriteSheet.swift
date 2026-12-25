import CCBoardView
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
    /// A credential the board made, shown once with Copy (CC-41): nil on every other sheet.
    public var made: WriteSheetMade? = nil
}

/// A credential the board made, in the sheet that made it (CC-41): its value once, with Copy,
/// and what to do with it. Nothing else shows it, and it goes as the sheet closes.
public struct WriteSheetMade: Equatable, Sendable {
    /// 'Invite ticket', 'Connector URL'.
    public let label: String
    /// The ticket, or the URL: what Copy puts on the pasteboard.
    public let value: String
    /// What to do with it, and that it is shown once.
    public let note: String
    /// 'Copy', then 'Copied' once pressed.
    public let copy: String
    /// What VoiceOver reads for the value: what it is, never the secret itself.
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

    /// The sheet for a write in a state. `recorder`: the name the board recorded for this
    /// board's last decision from this Mac, when the app has learned it.
    public static func sheet(_ write: ProposedWrite, recorder: String?, state: WriteConfirmationState) -> WriteSheet {
        // CC-38: a task's write has its own facts and words (TaskWriteSheet.swift), and CC-41's
        // change of an owner's administration its own (AdminSheet.swift).
        let request: ProposedWrite.Request
        let decision: BoardWrite.Decision
        switch write.kind {
        case .decide(let proposed, let decided): (request, decision) = (proposed, decided)
        case .task: return taskSheet(write, recorder: recorder, state: state)
        case .admin: return AdminSheetPresenter.sheet(write, state: state)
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
        facts.append(
            approve
                ? PageFact(label: "Open for", value: "Until \(request.taskId) closes")
                : PageFact(label: "Decision", value: "\(request.taskId) goes on without \(mode) access to \(request.zoneId)"))
        facts.append(PageFact(label: "Recorded as", value: recorded(recorder, board: write.board)))

        let lede = "CC sends this to \(write.board) once, after \(confirmation). Nothing is sent before."
        let status = status(write, state: state)
        let isOver = state.isOver && state != .cancelled
        return WriteSheet(
            title: "\(verb) \(request.id)?", lede: lede, facts: facts, status: status, confirm: isOver ? nil : verb,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending,
            canCancel: state != .sending, voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
    }

    /// The name the board records: the person who paired this Mac with the board. The board's
    /// pairing does not say who that is, so the app knows it only once a decision came back.
    static func recorded(_ recorder: String?, board: BoardName) -> String {
        guard let recorder else {
            return "Whoever paired this Mac with \(board), via mac. CC does not know their address: the board does not say it when a Mac is paired."
        }
        return "\(recorder), via mac: who paired this Mac with \(board)"
    }

    static func status(_ write: ProposedWrite, state: WriteConfirmationState) -> WriteSheetStatus? {
        let board = write.board.description
        let id = write.request?.id ?? ""
        switch state {
        case .ready(let note):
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
        case .refused(_, let message):
            return WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            return WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: message)
        case .cancelled, .made:
            return nil
        }
    }
}

extension WriteConfirmationState {
    /// The state without what it carries.
    enum Kind: Equatable {
        case ready, authenticating, sending, done, refused, failed, cancelled
        // CC-41
        case changed, made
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
        case .changed: .changed
        case .made: .made
        }
    }
}
