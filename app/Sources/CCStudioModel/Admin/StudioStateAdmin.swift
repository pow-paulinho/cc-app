import CCBoardView
import Foundation

// An owner's administration in the Studio's state (CC-41): what the core read of a board's
// members and machines, and of its organization's plan (CC-42), with the session of the person
// signed in (CC-37's ``StudioState/signedIn``), and how the last change sent from this Mac ended. Held in memory only, never written anywhere. A credential the board
// made is never held here: the sheet that made it shows it once, and it goes with the sheet.

/// What the Studio holds of one board's administration.
public struct BoardAdmin: Equatable, Sendable {
    /// The core's last answer for the organization's members: nil until one came.
    public var members: AdminRead.Answer?
    /// The core's last answer for the machines paired with the board: nil until one came.
    public var machines: AdminRead.Answer?
    /// CC-42: the core's last answer for the organization's plan: nil until one came.
    public var entitlement: AdminRead.Answer?
    /// How the last change sent from this Mac to the board ended.
    public var last: AdminOutcome?
    /// Moves with each change the board made, each ask to read the board again and each
    /// sign-in: the lists the window shows are read again each time it moves.
    public var generation = 0
    /// CC-82: the wait of the guided setup, once a connector was made for a client on this Mac:
    /// never the connector's URL (GuidedSetup.swift).
    public var setup: GuidedSetup?
    /// CC-82: the core's last answer for what a setup wrote, read with this Mac's key: nil until
    /// one came.
    public var wrote: SetupRead.Answer?

    public init(
        members: AdminRead.Answer? = nil, machines: AdminRead.Answer? = nil, entitlement: AdminRead.Answer? = nil, last: AdminOutcome? = nil,
        generation: Int = 0, setup: GuidedSetup? = nil, wrote: SetupRead.Answer? = nil
    ) {
        self.members = members
        self.machines = machines
        self.entitlement = entitlement
        self.last = last
        self.generation = generation
        self.setup = setup
        self.wrote = wrote
    }
}

/// How a change of an owner's administration ended, as its page says it after the sheet
/// closed: never the credential the board made.
public struct AdminOutcome: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        /// The board made the change, with what it said beside it.
        case changed(note: String?)
        /// The board made a credential, which the sheet showed once.
        case made(MadeCredential.Kind)
        /// The board refused it, in its own words.
        case refused(http: Int, message: String)
        /// No usable answer: `sent`, whether the request left the Mac.
        case failed(message: String, sent: Bool)
    }

    public let change: AdminChange
    public let ending: Ending

    public init(change: AdminChange, ending: Ending) {
        self.change = change
        self.ending = ending
    }
}

/// The lists the page on top reads with the person's session: the link asks the core for
/// them each time this changes.
public struct AdminShown: Equatable, Sendable {
    public let board: BoardName
    /// In the order they are read: the machines' page reads the members too, to name who
    /// paired each machine.
    public let lists: [AdminRead.List]
    public let generation: Int
    /// Who is signed in, by address: another person reads other lists.
    public let person: String?
}

/// What a page of an owner's administration knows besides what was read (CC-41).
public struct PageAdmin: Equatable, Sendable {
    /// The person signed in on this Mac (CC-37): nil while no one is.
    public var signedIn: SignedInPerson?
    /// Whether the core runs, so that a change can be sent.
    public var canSend: Bool
    /// How the last change sent from this Mac to the board ended.
    public var last: AdminOutcome?
    /// CC-42: the core's last answer for the organization's plan, which the Settings page shows
    /// while someone is signed in: nil until one came.
    public var plan: AdminRead.Answer?

    public init(signedIn: SignedInPerson? = nil, canSend: Bool = false, last: AdminOutcome? = nil, plan: AdminRead.Answer? = nil) {
        self.signedIn = signedIn
        self.canSend = canSend
        self.last = last
        self.plan = plan
    }

    /// The person signed in, by address: nil while no one is.
    public var person: String? { signedIn?.email }

    /// Whether the page offers an owner's changes: someone is signed in, and the core runs.
    /// Whether they may is the board's to say.
    public var offersChanges: Bool { signedIn != nil && canSend }

    /// One change of an owner's administration on `board`, made as the person signed in: the
    /// core sends it with their session. Offered only while ``offersChanges``.
    public func write(_ board: BoardName, _ change: AdminChange) -> ProposedWrite {
        ProposedWrite(board: board, admin: change, decider: decider(on: board))
    }

    /// Who makes a change on `board`: the person signed in.
    public func decider(on board: BoardName) -> ProposedWrite.Decider {
        .admin(board, signedIn: signedIn)
    }
}

extension ProposedWrite.Decider {
    /// Who makes a change of an owner's administration on `board` (CC-41): the person signed
    /// in, whether or not they belong to its organization, as of their sign-in: the board
    /// decides who may. With no one signed in, the paired Mac, for which the core sends nothing.
    public static func admin(_ board: BoardName, signedIn: SignedInPerson?) -> ProposedWrite.Decider {
        guard let signedIn else { return .pairedMac }
        return .person(email: signedIn.email, ownsOrganization: signedIn.ownsOrganization(of: board))
    }
}

extension StudioState {
    /// The person signed in on this Mac changed (CC-37): every board's lists are read again,
    /// and what was read with another person's session goes.
    mutating func signedInChanged() {
        for board in admin.keys {
            admin[board]?.members = nil
            admin[board]?.machines = nil
            admin[board]?.entitlement = nil
            admin[board]?.last = nil
            admin[board]?.generation += 1
            // CC-82: the wait for a connector's call reads the machines with a person's session.
            if signedIn == nil, admin[board]?.setup?.reads == .machines { admin[board]?.setup?.stopped = .signedOut }
        }
    }

    /// What the core answered of one of a board's lists. A list of a board not paired is not kept,
    /// nor the organization's plan once nobody is signed in: it was read with a person's session
    /// (CC-42).
    public mutating func receivedAdmin(_ answer: AdminRead.Answer) {
        guard let board = BoardName(answer.board), boards.contains(board) else { return }
        switch answer.list {
        case .members: admin[board, default: BoardAdmin()].members = answer
        case .machines:
            admin[board, default: BoardAdmin()].machines = answer
            // CC-82: whoever read it, the list says whether the connector made here called.
            waitedForCall(answer, on: board)
        case .entitlement:
            guard signedIn != nil else { return }
            admin[board, default: BoardAdmin()].entitlement = answer
        }
    }

    /// How a change of an owner's administration ended. Done, the lists are read again; a
    /// credential the board made is not kept, only that it was made.
    mutating func wroteAdmin(_ board: BoardName, _ change: AdminChange, _ outcome: WriteOutcome) {
        let ending: AdminOutcome.Ending
        var readAgain = false
        switch outcome {
        case .done:
            ending = .changed(note: nil)
            readAgain = true
        case .changed(let note):
            ending = .changed(note: note)
            readAgain = true
        case .made(let made):
            ending = .made(made.kind)
            readAgain = true
        case .refused(let http, let message, _):
            ending = .refused(http: http, message: message)
        case .failed(let message, let sent):
            ending = .failed(message: message, sent: sent)
            // It may have been done: the lists say whether.
            readAgain = sent
        // CC-62: only a move run as cycle ends so, never an owner's change.
        case .ran(let ran):
            ending = .failed(message: ran.printed, sent: ran.mayHaveHappened)
            readAgain = ran.mayHaveHappened
        }
        var held = admin[board] ?? BoardAdmin()
        held.last = AdminOutcome(change: change, ending: ending)
        if readAgain { held.generation += 1 }
        admin[board] = held
        // CC-82: a connector made for a client starts the wait for its first call.
        startSetup(board, change, outcome)
    }

    /// The lists the page on top reads, while the core runs: the members' page reads the
    /// members; the machines' page, the machines and then the members; the Settings page, the
    /// organization's plan, and only while someone is signed in (CC-42): signed out, the page
    /// says how to sign in, and the core is not asked.
    public var adminShown: AdminShown? {
        guard core.isRunning, let page else { return nil }
        let board: BoardName
        let lists: [AdminRead.List]
        switch page {
        case .members(let shown):
            board = shown
            lists = [.members]
        case .machines(let shown):
            board = shown
            lists = [.machines, .members]
        case .settings(let shown) where signedIn != nil:
            board = shown
            lists = [.entitlement]
        default:
            return nil
        }
        return AdminShown(board: board, lists: lists, generation: admin[board]?.generation ?? 0, person: signedIn?.email)
    }

    /// What a page of the board's administration knows besides what was read.
    public func pageAdmin(_ board: BoardName) -> PageAdmin {
        PageAdmin(signedIn: signedIn, canSend: core.isRunning, last: admin[board]?.last, plan: admin[board]?.entitlement)
    }
}
