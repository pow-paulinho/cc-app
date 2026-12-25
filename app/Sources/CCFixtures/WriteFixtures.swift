import CCBoardView
import CCStudioModel
import Foundation

/// The confirmation sheet in each state the task names (CC-29), with fixture data: a pending
/// access request of pow/commitcycle approved or denied, waiting for the person, waiting for
/// Touch ID, on its way, done, refused by a team board in its own words, and with no answer.
/// And the board's access requests' page once it refused a decision from this Mac. Foundation
/// only, so that the tests on Linux read the same sheets as the pictures.
public enum WriteFixtures {
    /// A state of the sheet: its name, the write, the name the board records when the app
    /// knows it, and where the confirmation is.
    public struct State: Sendable {
        public let name: String
        public let write: ProposedWrite
        public let recorder: String?
        public let state: WriteConfirmationState

        public var screen: WriteSheet {
            WriteSheetPresenter.sheet(write, recorder: recorder, state: state)
        }
    }

    /// The board's refusal of a paired machine's decision on a board with two members, word
    /// for word (pow/commitcycle apps/api/src/routes/access.ts:98-108 and solo.ts:58-68).
    public static let teamBoardRefusal =
        "This board has 2 members, so answering an access request from a paired machine is not the way through here — there is somebody to ask, "
        + "and cross-person approval is exactly what a board with more than one human is for (D-44). "
        + "The ordinary path still works: `cycle pause <task> --reason \"...\"` hands the grant back and "
        + "`cycle start <task>` re-earns it at the gate. "
        + "Answer it in the console, signed in as the zone’s owner: a machine token is one the "
        + "agent holds too, so on a board with somebody to ask it cannot be the one that says yes."

    /// The first pending request of the requests page's fixture, REQ-88 on pow/commitcycle.
    public static let request: ProposedWrite.Request = {
        let rows = PageFixtures.snapshot(
            PageAddress(board: StudioFixtures.commitcycle.description, place: .requests), kind: .requests, facts: .content
        ).requests?.rows ?? []
        return ProposedWrite.Request(rows[0])
    }()

    public static let approve = ProposedWrite(board: StudioFixtures.commitcycle, request: request, decision: .approved)
    public static let deny = ProposedWrite(board: StudioFixtures.commitcycle, request: request, decision: .denied)

    /// Every state, in the order the catalog draws them.
    public static let all: [State] = [
        State(name: "ready", write: approve, recorder: nil, state: .ready(note: nil)),
        State(name: "ready-deny", write: deny, recorder: "owner@example.com", state: .ready(note: nil)),
        State(
            name: "touch-id-cancelled", write: approve, recorder: nil,
            state: .ready(note: "Touch ID was cancelled, so nothing was sent.")),
        State(name: "authenticating", write: approve, recorder: nil, state: .authenticating),
        State(name: "sending", write: approve, recorder: nil, state: .sending),
        State(name: "done", write: approve, recorder: nil, state: .done(recordedBy: "owner@example.com")),
        State(name: "refused", write: approve, recorder: nil, state: .refused(http: 403, message: teamBoardRefusal)),
        State(
            name: "failed", write: approve, recorder: nil,
            state: .failed(
                message:
                    "dash.commitcycle.com did not answer within 10 s, and nothing was sent again. The board may have done it: the page shows it after the next read.",
                sent: true)),
    ]

    /// A state by name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }

    /// The board's access requests' page once pow/commitcycle refused a decision from this
    /// Mac: its words over the pending requests, each with Decide in the console again.
    public static func teamBoardRequests() -> StudioState {
        var state = PageFixtures.state(.requests, "content")
        state.wrote(approve, .refused(http: 403, message: teamBoardRefusal))
        return state
    }
}

/// The confirmation sheet held in one fixture state, for the catalog: its buttons change
/// nothing, and nothing is sent.
@MainActor
public final class WriteFixtureModel: WriteConfirmationViewModel {
    public var onChange: (@MainActor () -> Void)?
    private let fixture: WriteFixtures.State

    public init(_ fixture: WriteFixtures.State) {
        self.fixture = fixture
    }

    public var screen: WriteSheet {
        fixture.screen
    }

    public func confirm() {}

    public func cancel() {}
}
