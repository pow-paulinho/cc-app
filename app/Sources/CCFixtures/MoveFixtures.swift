import CCBoardView
import CCStudioModel
import Foundation

/// The confirmation sheet of each move of a task (CC-40), with fixture data on pow/cc-app:
/// start with the branch the gate derives, started, refused by the gate for its spec, and
/// with a branch it would not take; pause with its reason; cancel with none typed yet; hand
/// in with its note, and on its way; renew, and refused on a team board; send back, and
/// refused as an illegal move; and a reviewer's check and close, which wait for a person
/// signed in. Each board refusal is word for word (pow/commitcycle apps/api/src/gate.ts and
/// solo.ts). Foundation only, so that the tests on Linux read the same sheets as the pictures.
public enum MoveFixtures {
    /// A state of a move's sheet.
    public struct State: Sendable {
        public let name: String
        public let write: ProposedWrite
        public let recorder: String?
        public let state: WriteConfirmationState

        public var screen: WriteSheet {
            WriteSheetPresenter.sheet(write, recorder: recorder, state: state)
        }

        /// The sheet held in this state, as WriteFixtures' are.
        public var fixture: WriteFixtures.State {
            WriteFixtures.State(name: name, write: write, recorder: recorder, state: state)
        }
    }

    static let board = StudioFixtures.ccApp
    static let task = "CC-14"
    static let title = "The Studio window: a room for each paired board, read-only"
    static let branch = "task/CC-14-the-studio-window"

    /// The context the page gives a move of CC-14, at the fixtures' clock.
    static func context(_ change: (inout TaskMove.Context) -> Void = { _ in }) -> TaskMove.Context {
        var context = TaskMove.Context(
            branch: branch, grantEnds: StudioFixtures.now.addingTimeInterval(2 * 3600 + 40 * 60), qualityGate: "standard", criteria: 3, checked: 1,
            locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone)
        change(&context)
        return context
    }

    /// A move of CC-14 in `state`, with what was typed.
    public static func move(_ step: TaskMove.Step, state: String, typed: [TaskMove.Field: String] = [:], context: TaskMove.Context? = nil)
        -> ProposedWrite
    {
        var move = TaskMove(step: step, task: task, title: title, state: state, context: context ?? self.context())
        for (field, text) in typed { move.set(field, text) }
        return ProposedWrite(board: board, move: move)
    }

    /// The gate's refusal of a start whose spec is not written, every failure joined.
    public static let specRefusal =
        "Say what this should do. One sentence is enough. "
        + "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope. "
        + "Say how anyone would know this worked. It becomes the checklist at review."

    /// The board's refusal of a renewal on a board with two members (solo.ts:58-68).
    public static let teamBoardRenewal =
        "This board has 2 members, so renewing a grant in place is not the way through here — there is somebody to ask, "
        + "and cross-person approval is exactly what a board with more than one human is for (D-44). "
        + "The ordinary path still works: `cycle pause <task> --reason \"...\"` hands the grant back and "
        + "`cycle start <task>` re-earns it at the gate."

    /// The gate's refusal of a move the state does not allow: sent back once already.
    public static let illegalSendBack = "A task in \"In Progress\" can only move to In Review or Todo or Canceled — not In Progress."

    static let note = """
        ## Done
        The room, its rows and its notices.
        ## Verification
        swift test on Linux: 107 tests pass.
        ## Criteria
        1. Met: RenderScreens draws 14 states.
        """

    /// Every state, in the order the catalog draws them.
    public static let all: [State] = {
        let start = move(.start, state: "Todo")
        let pause = move(.pause, state: "In Progress", typed: [.reason: "Waiting on the design review of the room."])
        let handIn = move(.handIn, state: "In Progress", typed: [.note: note])
        let renew = move(.renew, state: "In Progress")
        let sendBack = move(.sendBack, state: "In Review", typed: [.reason: "Shift-Tab skips the chips."])
        return [
            State(name: "start", write: start, recorder: "owner@example.com", state: .ready(note: nil)),
            State(
                name: "start-done", write: start, recorder: "owner@example.com",
                state: .done(
                    recordedBy: "owner@example.com",
                    made: WriteMade(task: task, branch: branch, expires: StudioFixtures.iso(8 * 3600)))),
            State(name: "start-refused", write: start, recorder: "owner@example.com", state: .refused(http: 422, message: specRefusal)),
            State(
                name: "start-bad-branch", write: move(.start, state: "Todo", typed: [.branch: "task/CC-14 the studio window"]), recorder: nil,
                state: .ready(note: nil)),
            State(name: "pause", write: pause, recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "cancel", write: move(.cancel, state: "Todo"), recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "hand-in", write: handIn, recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "hand-in-sending", write: handIn, recorder: "owner@example.com", state: .sending),
            State(name: "renew", write: renew, recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "renew-refused", write: renew, recorder: "owner@example.com", state: .refused(http: 422, message: teamBoardRenewal)),
            State(name: "send-back", write: sendBack, recorder: "owner@example.com", state: .ready(note: nil)),
            State(name: "send-back-illegal", write: sendBack, recorder: "owner@example.com", state: .refused(http: 422, message: illegalSendBack)),
            State(
                name: "check",
                write: move(
                    .check(criterion: 2, checked: true), state: "In Review",
                    context: context { $0.criterion = "Tab reaches every control in reading order." }),
                recorder: "owner@example.com", state: .ready(note: nil)),
            State(
                name: "close", write: move(.close, state: "In Review", typed: [.evidence: "https://github.com/pow/cc-app/pull/41"]),
                recorder: "owner@example.com", state: .ready(note: nil)),
        ]
    }()

    /// A state by name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }
}
