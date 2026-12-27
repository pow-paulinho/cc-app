import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// Pair a board with a one-time link from the console's From the board (CC-36): the field
/// takes the line the console gives, and the view says what came of it without ever showing
/// the link back.
@Suite struct LinkPairingPresenterTests {
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let link = PairingFixtures.link

    func screen(_ phase: PairingPhase, text: String, core: CoreAvailability = .running) -> PairingScreen {
        PairingPresenter.screen(phase: phase, boardText: text, core: core, now: now, console: PairingFixtures.console)
    }

    var linkPhases: [PairingPhase] {
        [
            .collecting(pairing: nil), .collecting(pairing: "p"), .ticketRefused(message: "That link is not a connection invite.", used: false),
            .ticketRefused(message: "That link has already been used or has expired.", used: true),
            .ticketLost(.answerLost("That pairing was already collected.")), .ticketLost(.answerLost("")), .ticketLost(.coreStopped),
            .ticketLost(.notStored("The Keychain answered -25308.")), .ticketLost(.unconfirmed("A poll got no answer.")),
        ]
    }

    @Test func theFieldTakesTheConsolesLineAndOffersToPairWithIt() {
        for text in ["cycle connect \(link)", link, "  cycle connect \(link)\n"] {
            let pasted = screen(.empty, text: text)
            #expect(pasted.actions == [.init(operation: .pairWithLink, label: "Pair with the link", role: .primary, enabled: true, busy: false)])
            #expect(pasted.field?.label == "Board" && pasted.field?.error == nil)
        }
        #expect(screen(.empty, text: "pow/cc-app").actions.map(\.operation) == [.askForCode])
        #expect(screen(.empty, text: "").field?.hint
            == "Its tenant and repository, with a slash between them, as the console shows the board, or the one-time link From the board gives.")
        // No core: nothing to pair with.
        #expect(screen(.empty, text: link, core: .notRunning("CC's core stopped.")).actions.first?.enabled == false)
    }

    @Test func aLinkThatIsNotWholeIsNeverShownBack() {
        for text in ["cycle connect pair_3f9c", "pair_" + String(repeating: "a", count: 201), "cycle connect \(link) \(link)", "cycle \(link) now"] {
            let invalid = screen(.invalidBoard(text), text: text)
            let error = invalid.field?.error ?? ""
            #expect(error == "That is not the whole one-time link. Copy it again, whole, from where it was shown.", "\(text)")
            #expect(!error.contains("pair_"))
            #expect(invalid.announcement?.contains("pair_") != true)
        }
        #expect(InviteTicket("cycle connect pair_3f9c") == nil)
        #expect(InviteTicket("cycle connect \(link)")?.value == link)
        #expect(InviteTicket(" \(link) ")?.value == link)
        #expect(InviteTicket("npx cycle connect \(link)") == nil)
        #expect(InviteTicket("pair_abc/../x") == nil)
        #expect(InviteTicket("pair_ä\(String(repeating: "a", count: 10))") == nil)
        #expect(!InviteTicket.looksLikeOne("pow/cc-app") && InviteTicket.looksLikeOne("cycle connect") && InviteTicket.looksLikeOne("x pair_"))
        // Printed, a ticket never shows its token.
        let ticket = InviteTicket(link)!
        #expect("\(ticket)" == "an invite ticket" && String(reflecting: ticket) == "InviteTicket(redacted)")
        #expect(!"\(Mirror(reflecting: ticket).children.map(\.value))".contains("pair_3f9c2a"))
    }

    @Test func collectingTheKeySaysSoAndAnEndThatGaveNoKeySaysWhereANewLinkComesFrom() {
        let collecting = screen(.collecting(pairing: "p"), text: "")
        #expect(collecting.progress == "Collecting the key the link holds…" && collecting.field == nil)
        #expect(collecting.actions.map(\.operation) == [.close])
        #expect(collecting.announcement == "Collecting the key the link holds.")
        #expect(PairingPhase.collecting(pairing: nil).isUnderWay && PairingPhase.collecting(pairing: nil).board == nil)

        let used = screen(.ticketRefused(message: "That link has already been used or has expired", used: true), text: "")
        #expect(used.notices.map(\.title) == ["That link can no longer be used."] && used.notices.first?.tone == .info)
        #expect(used.notices.first?.detail
            == "That link has already been used or has expired. An owner of the board makes a new link on its Machines page in CC, "
            + "with Make an invite ticket. Or ask for a code instead.")
        #expect(used.field != nil && used.actions.map(\.operation) == [.askForCode])

        let refused = screen(.ticketRefused(message: "That link is not a connection invite.", used: false), text: "")
        #expect(refused.notices.first?.title == "The link gave no key." && refused.announcesAFailure)
    }

    @Test func aKeyThatMayNotHaveReachedThisMacSaysWhereToRevokeTheMachine() {
        let lost = screen(.ticketLost(.answerLost("That pairing was already collected.")), text: "")
        #expect(lost.notices.first?.title == "The key never reached this Mac." && lost.notices.first?.tone == .danger)
        #expect(lost.notices.first?.detail
            == "The board made a key for this Mac, and the answer carrying it was lost. The board says: “That pairing was already collected.” "
            + "That key still opens the board. If the board the link was for lists “a machine” under Machines, an owner revokes it on the "
            + "board's Machines page in CC: on this Mac once it is paired with the board, or on another Mac that is. "
            + "Then pair again, with a code or a new link.")
        // CC-41: no console link any more: Pair a board is the one button.
        #expect(lost.actions.map(\.operation) == [.pairAnother] && lost.actions.first?.role == .primary)
        #expect(lost.actions.allSatisfy { $0.place == nil })
        #expect(screen(.ticketLost(.coreStopped), text: "").notices.first?.title == "The key never reached this Mac.")
        #expect(screen(.ticketLost(.notStored("x")), text: "").notices.first?.title == "This Mac did not keep the key.")
        #expect(screen(.ticketLost(.unconfirmed("x")), text: "").notices.first?.title == "The key may never have reached this Mac.")
    }

    @Test func everyLinkStateHasATitleALedeAndAtMostOnePrimaryButton() {
        for phase in linkPhases {
            let screen = screen(phase, text: "")
            #expect(!screen.title.isEmpty && !screen.lede.isEmpty && screen.lede.count <= 78, "\(phase)")
            #expect(!screen.actions.isEmpty && screen.actions.filter { $0.role == .primary }.count <= 1, "\(phase)")
            let words = [screen.title, screen.lede] + screen.notices.flatMap { [$0.title, $0.detail] } + screen.actions.map(\.label)
            for text in words {
                #expect(!text.contains("CommitCycle") && !text.contains("!") && !text.contains("pair_"), "\(text)")
            }
        }
    }
}
