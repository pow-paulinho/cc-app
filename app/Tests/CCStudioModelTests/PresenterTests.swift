import Foundation
import Testing
@testable import CCStudioModel

/// Every state of the pairing view: its words, its notices and the buttons it offers.
@Suite struct PresenterTests {
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let label = "CC for Mac · Mac15,6 · 2026-11-30"

    func screen(
        _ phase: PairingPhase, text: String = "pow/cc-app", core: CoreAvailability = .running, signedIn: Bool = false
    ) -> PairingScreen {
        PairingPresenter.screen(
            phase: phase, boardText: text, core: core, now: now, console: StudioLinks(base: "https://dash.commitcycle.com"),
            signedIn: signedIn)
    }

    func operations(_ screen: PairingScreen) -> [PairingOperation] {
        screen.actions.map(\.operation)
    }

    let maybeLost = "A poll of dash.commitcycle.com got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled."

    /// Every phase, as the catalog draws them.
    var everyPhase: [PairingPhase] {
        [
            .empty, .invalidBoard("pow"), .boardLimit(board), .asking(board), .noCode(board, message: "Too many attempts from here."),
            .waiting(board, code: "KX7P-M3QH", expiresAt: now + 540, pairing: "p", label: label),
            .canceling(board, code: "KX7P-M3QH", expiresAt: now + 540, pairing: "p", label: label), .storing(board, typed: board),
            .paired(board, typed: board, replaced: 0), .paired(board, typed: board, replaced: 0, unread: "CC's core did not answer in time."),
            .revokingOld(board, typed: board), .revokingOld(board, typed: board, unread: "CC's core did not answer in time."),
            .oldKeyLive(board, typed: board, message: "dash.commitcycle.com answered 503, and nothing was sent again."),
            .oldKeyLive(
                board, typed: board, message: "dash.commitcycle.com answered 503, and nothing was sent again.",
                unread: "CC's core did not answer in time."),
            .gone(board, message: "That pairing expired — codes last 10 minutes. Run it again."),
            .lost(board, .answerLost("That pairing was already collected."), label: label),
            .lost(board, .unconfirmed(maybeLost), label: label),
            .lost(board, .coreStopped, label: label), .lost(board, .notStored("errSecInteractionNotAllowed"), label: label),
            .failed(board, message: "The board did not hand over a key."), .confirmUnpair(board), .unpairing(board),
            .unpairFailed(board, message: "dash.commitcycle.com answered 503, and nothing was sent again."),
            .unpaired(board),
        ]
    }

    @Test(arguments: [false, true]) func everyStateHasATitleALedeAndAtMostOnePrimaryButton(signedIn: Bool) {
        for phase in everyPhase {
            let screen = screen(phase, signedIn: signedIn)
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

    /// CC-41: the person signed in confirms the code in the app, behind Touch ID; the console's
    /// Connect a machine is no longer a button.
    @Test func theCodeIsShownWithTheMinutesLeftAndConfirmTheCode() throws {
        let waiting = screen(.waiting(board, code: "KX7P-M3QH", expiresAt: now + 545, pairing: "p", label: label), signedIn: true)
        let code = try #require(waiting.code)
        #expect(code.code == "KX7P-M3QH")
        #expect(code.spoken == "K X 7 P, M 3 Q H")
        #expect(code.timeLeft == "9 minutes left")
        #expect(code.steps == [
            "Press Confirm the code: CC shows what it sends to pow/cc-app.",
            "Confirm it with Touch ID or your password, and CC sends it once, as you.",
            "This Mac says Paired as soon as the key is in its Keychain.",
        ])
        #expect(waiting.lede == "Confirm this code, and pow/cc-app hands this Mac a key.")
        #expect(waiting.field == nil)
        #expect(waiting.progress == "Asking pow/cc-app every 2 seconds whether the code was confirmed.")
        #expect(operations(waiting) == [.confirmCode, .cancelPairing])
        #expect(waiting.actions.map(\.role) == [.primary, .cancel])
        #expect(waiting.actions[0].label == "Confirm the code")
        #expect(waiting.actions[0].hint == "Shows what CC sends, then asks for Touch ID or your password")
        #expect(waiting.actions.allSatisfy { $0.place == nil })
        #expect(waiting.announcement == "pow/cc-app gave the code K X 7 P, M 3 Q H. Confirm it.")
        // Without a core, the code cannot be confirmed.
        let noCore = screen(
            .waiting(board, code: "KX7P-M3QH", expiresAt: now + 545, pairing: "p", label: label), core: .notRunning("Gone."),
            signedIn: true)
        #expect(noCore.actions.first?.enabled == false)
    }

    /// CC-41: signed out, nothing in the app can confirm the code: the steps say to sign in, or
    /// where to type it, and the only button is Cancel.
    @Test func signedOutTheCodeSaysSignInAndOffersOnlyCancel() throws {
        let waiting = screen(.waiting(board, code: "KX7P-M3QH", expiresAt: now + 545, pairing: "p", label: label))
        let code = try #require(waiting.code)
        #expect(code.steps == [
            "Sign in to CC on this Mac, from Sign in… in CC's menu, to confirm the code here.",
            "Signed out, CC cannot confirm it on this Mac: the console at dash.commitcycle.com can. There, open Settings › Connect a machine for pow/cc-app, choose From an editor, type the code, and press Connect.",
            "This Mac says Paired as soon as the key is in its Keychain.",
        ])
        #expect(waiting.lede == "Sign in to confirm this code, and pow/cc-app hands this Mac a key.")
        #expect(operations(waiting) == [.cancelPairing])
        #expect(waiting.announcement == "pow/cc-app gave the code K X 7 P, M 3 Q H. Sign in to confirm it.")
    }

    @Test func cancelingTakesTheCodeBackAndIsBusyUntilTheCoreSays() {
        let canceling = screen(.canceling(board, code: "KX7P-M3QH", expiresAt: now + 545, pairing: "p", label: label))
        #expect(canceling.code == nil)
        #expect(canceling.field?.isEnabled == false)
        #expect(canceling.actions == [.init(operation: .cancelPairing, label: "Canceling…", role: .cancel, enabled: true, busy: true)])
    }

    @Test func storingSaysSoAndOffersOnlyClose() {
        let storing = screen(.storing(board, typed: board))
        #expect(storing.progress == "Storing the key from pow/cc-app in this Mac's Keychain…")
        #expect(storing.announcement == "Storing the key from pow/cc-app in this Mac's Keychain.")
        #expect(operations(storing) == [.close])
        #expect(storing.field == nil && storing.code == nil)
    }

    @Test func aTwentyFirstBoardIsRefusedWithWhatToDo() throws {
        let limit = screen(.boardLimit(board))
        let notice = try #require(limit.notices.first)
        #expect(notice.tone == .warning)
        #expect(notice.title == "This Mac holds keys for 20 boards.")
        #expect(notice.detail == "That is the most CC reads: unpair one in CC's menu, then ask for a code for pow/cc-app.")
        #expect(limit.field?.isEnabled == true)
        #expect(operations(limit) == [.askForCode])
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

        // The core did not take the boards again: its words, and never that CC reads the board.
        for phase in [
            PairingPhase.paired(board, typed: board, replaced: 0, unread: "CC's core did not answer in time."),
            .revokingOld(board, typed: board, unread: "CC's core did not answer in time."),
        ] {
            let unread = try #require(screen(phase).notices.first)
            #expect(unread.tone == .warning)
            #expect(unread.title == "Paired with pow/cc-app.")
            #expect(
                unread.detail
                    == "Its key is in this Mac's Keychain, but CC does not read the board with it yet: CC's core did not answer in time. Quit CC and open it again.")
        }
    }

    @Test func anOlderKeyTheBoardDidNotRevokeIsSaidToStillOpenTheBoard() throws {
        let noAnswer = "dash.commitcycle.com answered 503, and nothing was sent again."
        let live = screen(.oldKeyLive(board, typed: board, message: noAnswer))
        let notice = try #require(live.notices.first)
        #expect(notice.tone == .warning)
        #expect(notice.title == "The older key still opens pow/cc-app.")
        #expect(
            notice.detail
                == "This Mac reads the board with its new key, and the board did not revoke the one this Mac held before. \(noAnswer) "
                + "The Keychain keeps both until the board revokes the older one: revoke it again, or revoke the older machine under Machines.")
        // No field: Pair another board leaves it, as Paired does.
        #expect(operations(live) == [.revokeOldKeys, .close, .pairAnother])
        #expect(live.actions.map(\.role) == [.primary, .secondary, .secondary])
        #expect(live.field == nil)
        #expect(screen(.revokingOld(board, typed: board)).progress == "Revoking the older key this Mac held for pow/cc-app…")

        // The core did not take the boards again: never that this Mac reads the board with its new key.
        let unread = try #require(screen(.oldKeyLive(board, typed: board, message: noAnswer, unread: "CC's core did not answer in time.")).notices.first)
        #expect(unread.tone == .warning)
        #expect(unread.title == "The older key still opens pow/cc-app.")
        #expect(
            unread.detail
                == "The new key is in this Mac's Keychain, but CC does not read the board with it yet: CC's core did not answer in time. "
                + "The board did not revoke the key this Mac held before. \(noAnswer) "
                + "The Keychain keeps both until the board revokes the older one: revoke it again, which hands CC the new key first, "
                + "or revoke the older machine under Machines.")
    }

    @Test func a410ShowsTheBoardsWordsAndOffersANewCode() throws {
        let gone = screen(.gone(board, message: "That pairing expired — codes last 10 minutes. Run it again."))
        let notice = try #require(gone.notices.first)
        #expect(notice.tone == .info)
        #expect(notice.detail == "That pairing expired — codes last 10 minutes. Run it again.")
        #expect(gone.actions == [.init(operation: .askForCode, label: "Ask for a new code", role: .primary, enabled: true, busy: false)])
        #expect(gone.field?.isEnabled == true)
    }

    /// Offline, the core's words say what failed in plain words, never a JavaScript error's
    /// name (CC-17), and the view shows them whole, as an alert, with a code to ask for again.
    @Test func noCodeFromABoardThatCannotBeReachedShowsTheCoresWordsWhole() throws {
        let offline = "Could not reach dash.commitcycle.com: this Mac could not look up its address, and nothing was sent again."
        let noCode = screen(.noCode(board, message: offline))
        let notice = try #require(noCode.notices.first)
        #expect(notice.tone == .danger)
        #expect(notice.title == "No code from pow/cc-app.")
        #expect(notice.detail == offline)
        #expect(noCode.announcement == "No code from pow/cc-app. \(offline)")
        #expect(noCode.announcesAFailure)
        #expect(noCode.actions == [.init(operation: .askForCode, label: "Ask for a code", role: .primary, enabled: true, busy: false)])
        #expect(noCode.field?.isEnabled == true)
    }

    @Test func aLostKeyNamesTheMachineToRemoveInTheConsole() throws {
        let lost = screen(.lost(board, .answerLost("That pairing was already collected."), label: label))
        let notice = try #require(lost.notices.first)
        #expect(notice.tone == .danger)
        #expect(notice.isAlert)
        #expect(notice.title == "The key never reached this Mac.")
        #expect(notice.detail.contains("The board says: “That pairing was already collected.”"))
        #expect(notice.detail.contains("open Machines for pow/cc-app and revoke “\(label)”"))
        // No field: Open Machines shows the board's machines in the Studio, Ask for a new code
        // asks again for the board typed, and Pair another board brings the field back.
        #expect(operations(lost) == [.openMachines, .askForCode, .pairAnother])
        #expect(lost.actions.map(\.role) == [.primary, .secondary, .secondary])
        #expect(lost.actions[0].place == .machines(board))
        #expect(lost.actions[0].label == "Open Machines")
        #expect(lost.field == nil)

        for loss in [KeyLoss.coreStopped, .notStored("The Keychain refused."), .unconfirmed(maybeLost)] {
            let detail = screen(.lost(board, loss, label: label)).notices.first?.detail ?? ""
            #expect(detail.contains("“\(label)”"), "\(loss)")
        }
        let notKept = try #require(screen(.lost(board, .notStored("The Keychain refused."), label: label)).notices.first)
        #expect(notKept.title == "This Mac did not keep the key.")
        #expect(notKept.detail.hasPrefix("The Keychain refused. The key still opens pow/cc-app:"))
        // The board never said it made a key: the machine is removed if Machines lists it.
        let maybe = try #require(screen(.lost(board, .unconfirmed(maybeLost), label: label)).notices.first)
        #expect(maybe.title == "The key may never have reached this Mac.")
        #expect(maybe.detail == "\(maybeLost) If Machines lists “\(label)” for pow/cc-app, revoke it there, then ask for a new code.")
        #expect(screen(.lost(board, .coreStopped, label: label)).notices.first?.title == "The key never reached this Mac.")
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

    /// CC-41: no state of the pairing view opens the browser any more.
    @Test func noStateOpensTheConsole() {
        for signedIn in [false, true] {
            for phase in everyPhase {
                for action in screen(phase, signedIn: signedIn).actions {
                    if let place = action.place, !place.isInApp { Issue.record("\(phase): \(action.label) opens the browser") }
                }
            }
        }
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
