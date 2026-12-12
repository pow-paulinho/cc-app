import Foundation
import Testing
@testable import CCStudioModel

/// Every state of the pairing view: its words, its notices and the buttons it offers.
@Suite struct PresenterTests {
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let label = "CC for Mac · Mac15,6 · 2026-11-30"

    func screen(_ phase: PairingPhase, text: String = "pow/cc-app", core: CoreAvailability = .running) -> PairingScreen {
        PairingPresenter.screen(phase: phase, boardText: text, core: core, now: now)
    }

    func operations(_ screen: PairingScreen) -> [PairingOperation] {
        screen.actions.map(\.operation)
    }

    /// Every phase, as the catalog draws them.
    var everyPhase: [PairingPhase] {
        [
            .empty, .invalidBoard("pow"), .asking(board), .noCode(board, message: "Too many attempts from here."),
            .waiting(board, code: "KX7P-M3QH", expiresAt: now + 540, pairing: "p", label: label),
            .paired(board, typed: board, replaced: 0), .revokingOld(board, typed: board),
            .oldKeyLive(board, typed: board, message: "dash.commitcycle.com answered 503, and nothing was sent again."),
            .gone(board, message: "That pairing expired — codes last 10 minutes. Run it again."),
            .lost(board, .answerLost("That pairing was already collected."), label: label),
            .lost(board, .coreStopped, label: label), .lost(board, .notStored("errSecInteractionNotAllowed"), label: label),
            .failed(board, message: "The board did not hand over a key."), .confirmUnpair(board), .unpairing(board),
            .unpairFailed(board, message: "dash.commitcycle.com answered 503, and nothing was sent again."),
            .unpaired(board),
        ]
    }

    @Test func everyStateHasATitleALedeAndAtMostOnePrimaryButton() {
        for phase in everyPhase {
            let screen = screen(phase)
            #expect(!screen.title.isEmpty && !screen.lede.isEmpty, "\(phase)")
            // The lede keeps to the design system's measure, however wide the window.
            #expect(screen.lede.count <= 78, "\(screen.lede.count) characters: \(screen.lede)")
            #expect(!screen.actions.isEmpty, "\(phase)")
            #expect(screen.actions.filter { $0.role == .primary }.count <= 1, "\(phase)")
            #expect(Set(screen.actions.map(\.operation)).count == screen.actions.count, "\(phase)")
            // The copy says CC, never the full name.
            let words = [screen.title, screen.lede] + screen.notices.flatMap { [$0.title, $0.detail] }
                + screen.actions.map(\.label) + (screen.code?.steps ?? [])
            for text in words {
                #expect(!text.contains("CommitCycle"), "\(text)")
                #expect(!text.contains("!"), "\(text)")
            }
        }
    }

    @Test func theEmptyViewAsksForTheBoardAndOffersACodeOnceANameIsTyped() {
        let empty = screen(.empty, text: "")
        #expect(empty.title == "Pair a board")
        #expect(empty.field?.label == "Board")
        #expect(empty.field?.placeholder == "tenant/repo")
        #expect(empty.field?.isEnabled == true)
        #expect(empty.field?.error == nil)
        #expect(empty.notices.isEmpty)
        #expect(empty.actions == [.init(operation: .askForCode, label: "Ask for a code", role: .primary, enabled: false, busy: false)])
        #expect(screen(.empty, text: "pow/cc-app").actions.first?.enabled == true)
    }

    @Test func aNameThatIsNotABoardsIsSaidUnderTheFieldWithItsFix() {
        let invalid = screen(.invalidBoard("pow"), text: "pow")
        #expect(invalid.field?.error == "“pow” is not a board's name. Type its tenant and repository with a slash between them, as in pow/cc-app.")
        #expect(invalid.actions.first?.operation == .askForCode)
        let long = PairingPresenter.invalidBoard(String(repeating: "x", count: 200))
        #expect(long.count < 160)
    }

    @Test func askingIsBusyAndKeepsTheFieldAsTyped() {
        let asking = screen(.asking(board))
        #expect(asking.field?.isEnabled == false)
        #expect(asking.actions == [.init(operation: .askForCode, label: "Asking for a code…", role: .primary, enabled: true, busy: true)])
    }

    @Test func theCodeIsShownWithTheMinutesLeftAndTheConsoleToTypeItIn() throws {
        let waiting = screen(.waiting(board, code: "KX7P-M3QH", expiresAt: now + 545, pairing: "p", label: label))
        let code = try #require(waiting.code)
        #expect(code.code == "KX7P-M3QH")
        #expect(code.spoken == "K X 7 P, M 3 Q H")
        #expect(code.timeLeft == "9 minutes left")
        #expect(code.steps.count == 3)
        #expect(code.steps[1] == "Choose From an editor, type the code, and press Connect.")
        #expect(waiting.field == nil)
        #expect(waiting.progress == "Asking pow/cc-app every 2 seconds whether the code was typed.")
        #expect(operations(waiting) == [.openConsole, .cancelPairing])
        #expect(waiting.actions.map(\.role) == [.primary, .cancel])
    }

    @Test(arguments: [
        (601.0, "10 minutes left"), (120, "2 minutes left"), (119, "1 minute left"), (60, "1 minute left"),
        (59, "Less than a minute left"), (0, "The code has expired"), (-30, "The code has expired"),
    ])
    func theTimeLeftIsInWholeMinutesRoundedDown(_ seconds: Double, _ text: String) {
        #expect(PairingPresenter.timeLeft(until: now + seconds, now: now) == text)
    }

    @Test func pairedSaysSoAndNamesTheBoardTheConsoleChose() throws {
        let paired = screen(.paired(board, typed: board, replaced: 0))
        let notice = try #require(paired.notices.first)
        #expect(notice.tone == .success)
        #expect(notice.title == "Paired with pow/cc-app.")
        #expect(operations(paired) == [.close, .pairAnother])

        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        let changed = screen(.paired(other, typed: board, replaced: 1)).notices.first
        #expect(changed?.title == "Paired with pow/commitcycle.")
        #expect(changed?.detail.hasPrefix("The console paired this Mac with pow/commitcycle, the board it had open, rather than pow/cc-app.") == true)
        #expect(changed?.detail.hasSuffix("The board revoked the older key this Mac held.") == true)
    }

    @Test func anOlderKeyTheBoardDidNotRevokeIsSaidToStillOpenTheBoard() throws {
        let live = screen(.oldKeyLive(board, typed: board, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        let notice = try #require(live.notices.first)
        #expect(notice.tone == .warning)
        #expect(notice.title == "The older key still opens pow/cc-app.")
        #expect(notice.detail.contains("dash.commitcycle.com answered 503, and nothing was sent again."))
        #expect(notice.detail.contains("The Keychain keeps both"))
        #expect(operations(live) == [.revokeOldKeys, .close])
        #expect(screen(.revokingOld(board, typed: board)).progress == "Revoking the older key this Mac held for pow/cc-app…")
    }

    @Test func a410ShowsTheBoardsWordsAndOffersANewCode() throws {
        let gone = screen(.gone(board, message: "That pairing expired — codes last 10 minutes. Run it again."))
        let notice = try #require(gone.notices.first)
        #expect(notice.tone == .info)
        #expect(notice.detail == "That pairing expired — codes last 10 minutes. Run it again.")
        #expect(gone.actions == [.init(operation: .askForCode, label: "Ask for a new code", role: .primary, enabled: true, busy: false)])
        #expect(gone.field?.isEnabled == true)
    }

    @Test func aLostKeyNamesTheMachineToRemoveInTheConsole() throws {
        let lost = screen(.lost(board, .answerLost("That pairing was already collected."), label: label))
        let notice = try #require(lost.notices.first)
        #expect(notice.tone == .danger)
        #expect(notice.isAlert)
        #expect(notice.title == "The key never reached this Mac.")
        #expect(notice.detail.contains("The board says: “That pairing was already collected.”"))
        #expect(notice.detail.contains("open Settings › Connect a machine for pow/cc-app and revoke “\(label)”"))
        #expect(operations(lost) == [.openConsole, .askForCode])
        #expect(lost.actions.map(\.role) == [.primary, .secondary])

        for loss in [KeyLoss.coreStopped, .notStored("The Keychain refused.")] {
            let detail = screen(.lost(board, loss, label: label)).notices.first?.detail ?? ""
            #expect(detail.contains("“\(label)”"), "\(loss)")
        }
    }

    @Test func unpairAsksFirstAndKeepsTheKeyWhenTheBoardDidNotRevokeIt() throws {
        let confirm = screen(.confirmUnpair(board))
        #expect(confirm.title == "Unpair pow/cc-app?")
        #expect(confirm.actions == [
            .init(operation: .unpair, label: "Unpair", role: .destructive, enabled: true, busy: false),
            .init(operation: .keepPaired, label: "Cancel", role: .cancel, enabled: true, busy: false),
        ])
        #expect(!confirm.announcesAFailure)
        // Once the revoke is on its way, nothing can take it back: Unpairing…, busy, alone.
        let unpairing = screen(.unpairing(board))
        #expect(unpairing.actions == [.init(operation: .unpair, label: "Unpairing…", role: .destructive, enabled: true, busy: true)])

        let failed = screen(.unpairFailed(board, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        let notice = try #require(failed.notices.first)
        #expect(notice.title == "pow/cc-app is still paired.")
        #expect(notice.detail == "The board did not revoke this Mac's key, so the Keychain keeps it. dash.commitcycle.com answered 503, and nothing was sent again.")
        #expect(operations(failed) == [.unpair, .keepPaired])
        // A failure is announced as an alert; a result, as a status.
        #expect(failed.announcesAFailure)
        #expect(!screen(.unpaired(board)).announcesAFailure)

        let unpaired = screen(.unpaired(board))
        #expect(unpaired.title == "pow/cc-app is unpaired")
        #expect(operations(unpaired) == [.close, .pairAnother])
        #expect(unpaired.announcement != nil)
    }

    @Test func withNoCoreNothingThatNeedsOneIsOffered() throws {
        let core = CoreAvailability.notRunning("CC's core stopped (status 3), and was started again 3 times in a minute.")
        for phase in everyPhase {
            let screen = screen(phase, core: core)
            let notice = try #require(screen.notices.first, "\(phase)")
            #expect(notice.title == "CC's core is not running.")
            #expect(notice.detail.hasPrefix("CC's core stopped (status 3)"))
            for action in screen.actions where [.askForCode, .unpair, .revokeOldKeys].contains(action.operation) {
                #expect(!action.enabled, "\(phase): \(action.label)")
            }
        }
    }

    @Test func theConsoleLinkOpensConnectAMachineForTheBoard() {
        #expect(
            PairingPresenter.consoleURL(base: "https://dash.commitcycle.com", board: board)?.absoluteString
                == "https://dash.commitcycle.com/settings?board=pow/cc-app#connect")
        #expect(
            PairingPresenter.consoleURL(base: "https://dash.commitcycle.com/", board: nil)?.absoluteString
                == "https://dash.commitcycle.com/settings#connect")
        #expect(PairingPresenter.consoleURL(base: "file:///etc/passwd", board: board) == nil)
        #expect(PairingPresenter.consoleURL(base: "dash.commitcycle.com", board: board) == nil)
    }

    @Test func anAnswersTimeIsReadWithOrWithoutFractions() {
        #expect(PairingPresenter.date("2026-11-30T00:53:20Z") == now)
        #expect(PairingPresenter.date("2026-11-30T00:53:20.000Z") == now)
        #expect(PairingPresenter.date("yesterday") == nil)
    }

    @Test func aMessageEndsAsASentence() {
        #expect(PairingPresenter.sentence("Too many attempts from here") == "Too many attempts from here.")
        #expect(PairingPresenter.sentence(" Done. ") == "Done.")
        #expect(PairingPresenter.sentence("") == "")
    }
}
