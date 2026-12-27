import CCBoardView
import Foundation

// The guided setup in the Studio's state (CC-82), as the console's Welcome walks it
// (pow/commitcycle apps/dashboard/src/views/Welcome.vue): a connector made for a client, the wait
// for its first call, then for the setup the client runs, and what the setup wrote. Held in
// memory only, never written anywhere. The connector's URL is never held here: the sheet that
// made it showed it once and it went with the sheet. Only the connector's machine id is kept,
// which is not secret: it is the id the board's machines list shows every member.

/// The wait of one board's guided setup on this Mac: for the first call of the connector made
/// for `client`, then for the setup to run. It reads only while the Studio's window is open, for
/// ``limit`` at most each step, and says why it stopped.
public struct GuidedSetup: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Waiting for the connector's first call: the machines list is read every
        /// ``GuidedSetup/machinesInterval``.
        case call
        /// The board saw the connector call, at `calledAt` (ISO 8601), and its map holds no zone
        /// yet: what the setup wrote is read every ``GuidedSetup/setupInterval``.
        case setup(calledAt: String)
        /// The connector called, and the board's map holds a zone: the setup ran. Nothing more is read.
        case done(calledAt: String)
    }

    /// Why the wait stopped reading.
    public enum Stop: Equatable, Sendable {
        /// ``GuidedSetup/limit`` passed without what it waited for.
        case limit
        /// The Studio's window closed.
        case windowClosed
        /// Nobody is signed in on this Mac, so the machines list cannot be read.
        case signedOut
        /// The connector is no longer listed with the machines: it was revoked.
        case revoked
        /// The board refused the read, or cannot answer it: its words, or the core's.
        case refused(String)
    }

    /// The client the connector was made for.
    public let client: SetupClient
    /// The connector's machine id in the board's list: not secret.
    public let machine: String
    public internal(set) var step: Step
    /// When this step's wait began, or began again: ``limit`` counts from it. Nil until the
    /// link's next round, which sets it.
    public internal(set) var since: Date?
    /// Why it stopped reading: nil while it reads, and once it is done.
    public internal(set) var stopped: Stop?
    /// The last read failed, in the core's words: the next is tried.
    public internal(set) var trouble: String?

    /// How long each step waits, from when it began or began again: the console's Welcome waits
    /// for as long as its page is open; the app stops after 15 minutes, and says so.
    public static let limit: TimeInterval = 15 * 60
    /// How often the machines list is read while waiting for the call: 6 a minute, counted
    /// against the board's 60 (core/PROTOCOL.md, "The guided setup").
    public static let machinesInterval: Duration = .seconds(10)
    /// How often what the setup wrote is read while waiting for it: 4 a minute, within the pages'
    /// share of 5.
    public static let setupInterval: Duration = .seconds(15)

    public init(client: SetupClient, machine: String, step: Step = .call, since: Date? = nil, stopped: Stop? = nil, trouble: String? = nil) {
        self.client = client
        self.machine = machine
        self.step = step
        self.since = since
        self.stopped = stopped
        self.trouble = trouble
    }

    /// What it reads next, while it reads: nil once it stopped, and once it is done.
    public var reads: Read? {
        guard stopped == nil else { return nil }
        switch step {
        case .call: return .machines
        case .setup: return .setup
        case .done: return nil
        }
    }

    /// Whether the connector called and the setup has not run yet: the page hands over the prompt
    /// that runs it.
    public var awaitsSetup: Bool {
        if case .setup = step { return true }
        return false
    }

    /// When the board saw the connector call: nil while it has not.
    public var calledAt: String? {
        switch step {
        case .call: nil
        case .setup(let at), .done(let at): at
        }
    }

    /// What a wait reads.
    public enum Read: Equatable, Sendable {
        /// `admin.read` of the machines, with the person's session.
        case machines
        /// `setup.read`, with this Mac's key.
        case setup
    }

    /// Wait again, as ⌘R and Wait again ask: a stopped wait reads again, for ``limit`` more.
    mutating func resume() {
        guard stopped != nil else { return }
        stopped = nil
        since = nil
        trouble = nil
    }
}

/// One read a wait asks for now: the link reads it, and hands the model the answer.
public struct SetupWaitRead: Equatable, Sendable {
    public let board: BoardName
    public let read: GuidedSetup.Read
}

/// What the Machines page reads of a board's setup with this Mac's key: the link asks the core
/// for it each time this changes.
public struct SetupShown: Equatable, Sendable {
    public let board: BoardName
    public let generation: Int
}

extension StudioState {
    /// The reads the waits ask for now, each running wait's next: the link calls this each round,
    /// while the window is open. A wait whose step began more than ``GuidedSetup/limit`` ago
    /// stops; one that began again since the last round starts counting now.
    public mutating func setupReads(at now: Date) -> [SetupWaitRead] {
        var reads: [SetupWaitRead] = []
        for board in admin.keys.sorted(by: { $0.description < $1.description }) {
            guard var setup = admin[board]?.setup, setup.reads != nil else { continue }
            if let since = setup.since {
                if now.timeIntervalSince(since) >= GuidedSetup.limit { setup.stopped = .limit }
            } else {
                setup.since = now
            }
            if admin[board]?.setup != setup { admin[board]?.setup = setup }
            if let read = setup.reads { reads.append(SetupWaitRead(board: board, read: read)) }
        }
        return reads
    }

    /// Whether a wait reads, so that the link polls while the window is open.
    public var setupWaiting: Bool {
        admin.values.contains { $0.setup?.reads != nil }
    }

    /// The Studio's window closed: every wait stops reading, and says so.
    public mutating func setupWindowClosed() {
        for board in admin.keys where admin[board]?.setup?.reads != nil {
            admin[board]?.setup?.stopped = .windowClosed
        }
    }

    /// What the core answered of the machines list for the wait of a connector's call: a list
    /// read replaces the page's, as any read does; a read that failed is said on the wait alone,
    /// and the list the page shows stays as it was.
    public mutating func waited(_ answer: AdminRead.Answer) {
        guard answer.list == .machines, let board = BoardName(answer.board), boards.contains(board) else { return }
        if answer.status == .read {
            receivedAdmin(answer)
        } else {
            waitedForCall(answer, on: board)
        }
    }

    /// What the core answered of a board's setup, as the Machines page shows it, and for the
    /// wait: the map holds a zone, and the setup ran. Not kept for a board not paired. `waiting`:
    /// the wait read it, and a read that failed is said on the wait alone, over what was read.
    public mutating func receivedSetup(_ answer: SetupRead.Answer, waiting: Bool = false) {
        guard let board = BoardName(answer.board), boards.contains(board) else { return }
        var held = admin[board] ?? BoardAdmin()
        if !waiting || answer.status == .read || held.wrote?.status != .read { held.wrote = answer }
        if var setup = held.setup, case .setup(let calledAt) = setup.step {
            // What the board says ran moves the wait on, even one that stopped; trouble reading is
            // said only on a wait that still reads.
            let reads = setup.stopped == nil
            switch answer.status {
            case .read:
                if (answer.zones ?? 0) > 0 {
                    setup.step = .done(calledAt: calledAt)
                    setup.stopped = nil
                    setup.trouble = nil
                } else if reads {
                    setup.trouble = nil
                }
            case .unreachable:
                if reads { setup.trouble = answer.message }
            case .notFound, .notPaired, .refused:
                if reads { setup.stopped = .refused(answer.message ?? "\(board) did not show what the setup wrote.") }
            }
            held.setup = setup
        }
        admin[board] = held
    }

    /// The machines list, for the wait of the call: the connector's row says when it called. What
    /// the board says happened moves the wait on, even one that stopped: the call, or the
    /// connector gone from the list. Trouble reading is said only on a wait that still reads.
    mutating func waitedForCall(_ answer: AdminRead.Answer, on board: BoardName) {
        guard var setup = admin[board]?.setup, setup.step == .call else { return }
        let reads = setup.stopped == nil
        switch answer.status {
        case .read:
            let rows = answer.machines
            if let seen = rows?.rows.first(where: { $0.id == setup.machine })?.lastSeenAt {
                let ran = (admin[board]?.wrote?.zones ?? 0) > 0
                setup.step = ran ? .done(calledAt: seen) : .setup(calledAt: seen)
                setup.since = nil
                setup.stopped = nil
                setup.trouble = nil
            } else if let rows, rows.leftOut == 0, !rows.rows.contains(where: { $0.id == setup.machine }) {
                setup.stopped = .revoked
                setup.trouble = nil
            } else if reads {
                setup.trouble = nil
            }
        case .signedOut:
            if reads { setup.stopped = .signedOut }
        case .refused:
            if reads { setup.stopped = .refused(answer.message ?? "\(board) refused to list its machines.") }
        case .failed:
            if reads { setup.trouble = answer.message }
        }
        admin[board]?.setup = setup
    }

    /// A connector the board made for a client starts the wait for its first call, when the
    /// board's answer named its machine.
    mutating func startSetup(_ board: BoardName, _ change: AdminChange, _ outcome: WriteOutcome) {
        guard case .connector(let client) = change, case .made(let made) = outcome, made.kind == .connector,
            let machine = made.machine
        else { return }
        admin[board, default: BoardAdmin()].setup = GuidedSetup(client: client, machine: machine)
    }

    /// Wait again, as ⌘R and Wait again ask.
    mutating func resumeSetup(_ board: BoardName) {
        admin[board]?.setup?.resume()
    }

    /// What the Machines page reads of the board's setup, while it is on top, the core runs and
    /// someone is signed in, as the page shows it only then: read again each time the lists are.
    public var setupShown: SetupShown? {
        guard core.isRunning, signedIn != nil, case .machines(let board) = page else { return nil }
        return SetupShown(board: board, generation: admin[board]?.generation ?? 0)
    }
}
