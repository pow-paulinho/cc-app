import CCBoardView
import Foundation

// CC-72: the console's card flags (pow/commitcycle apps/dashboard/src/lib/use-board.ts, flagsFor),
// on every row that shows a task: the Board page's cards, the room's rows, the menu's rows and the
// task page's head. Each is a fact of the board: the core's signals and open pull requests, from
// GET task-facts, and a task In Progress's grant, whose time the app compares with its own clock,
// as the console compares it with the browser's. Nothing here is the app's own judgement.

/// One of the console's card flags.
public enum TaskFlag: Hashable, Sendable {
    /// In Review, and every pull request merged, as GitHub said it: 'PR merged'.
    case merged
    /// Pull requests open or a draft, in any state: '2 PR open'.
    case open(Int)
    /// In Review, and the closing gate refused the merge: 'Needs attention'.
    case attention
    /// In Review for 14 days with no pull request: 'No PR in 14 days'.
    case noPR
    /// In Progress, and its grant's time is up: 'Grant expired'.
    case grantExpired
    /// Its .md record says another state than the board: '.md diverges'.
    case diverges

    /// The flags of a task, in the console's order: PR merged, N PR open, needs attention, no
    /// PR in 14 days, grant expired, .md diverges. `signals` and `openPrs` are the core's;
    /// `grantExpires` the grant's own expiry, read only In Progress, as the console reads it.
    public static func of(
        state: String, signals: [BoardView.Signal], openPrs: Int?, grantExpires: String?, now: Date
    ) -> [TaskFlag] {
        var flags: [TaskFlag] = []
        if signals.contains(.merged) { flags.append(.merged) }
        if let open = openPrs, open > 0 { flags.append(.open(open)) }
        if signals.contains(.attention) { flags.append(.attention) }
        if signals.contains(.noPR) { flags.append(.noPR) }
        if state == "In Progress", let expires = grantExpires.flatMap(PairingPresenter.date), expires <= now {
            flags.append(.grantExpired)
        }
        if signals.contains(.diverges) { flags.append(.diverges) }
        return flags
    }

    /// The grant's own expiry, of a grant the board holds: none while it is not read, or there
    /// is none.
    public static func expiry(of grant: BoardView.Grant) -> String? {
        if case .granted(let expires, _) = grant { return expires }
        return nil
    }

    /// The flag of one of the core's signals.
    public init(_ signal: BoardView.Signal) {
        switch signal {
        case .merged: self = .merged
        case .attention: self = .attention
        case .noPR: self = .noPR
        case .diverges: self = .diverges
        }
    }

    /// The console's words, in sentence case, a count in the Mac's numbers: 'PR merged',
    /// '2 PR open', 'Needs attention'.
    public func text(_ context: StudioContext) -> String {
        guard case .open(let count) = self else { return words }
        return "\(StudioPresenter.number(count, context)) PR open"
    }

    /// What VoiceOver says of it, in words a listener follows, a count in the Mac's numbers:
    /// 'every pull request merged', '2 pull requests open'.
    public func spoken(_ context: StudioContext) -> String {
        guard case .open(let count) = self else { return spokenWords }
        return "\(StudioPresenter.number(count, context)) \(count == 1 ? "pull request" : "pull requests") open"
    }

    /// The console's words, a count in digits.
    public var words: String {
        switch self {
        case .merged: "PR merged"
        case .open(let count): "\(count) PR open"
        case .attention: "Needs attention"
        case .noPR: "No PR in 14 days"
        case .grantExpired: "Grant expired"
        case .diverges: ".md diverges"
        }
    }

    /// What VoiceOver says of it, a count in digits.
    public var spokenWords: String {
        switch self {
        case .merged: "every pull request merged"
        case .open(let count): "\(count) \(count == 1 ? "pull request" : "pull requests") open"
        case .attention: "needs attention"
        case .noPR: "no pull request in 14 days"
        case .grantExpired: "grant expired"
        case .diverges: "its .md record says another state"
        }
    }

    /// The console's colours: a merge in the brand's own, open pull requests in success, and
    /// every other flag a warning.
    public var tone: PageTone {
        switch self {
        case .merged: .primary
        case .open: .success
        case .attention, .noPR, .grantExpired, .diverges: .warning
        }
    }

    /// The flag as a chip, which VoiceOver reads as 'Flag: every pull request merged'.
    public func chip(_ context: StudioContext) -> Chip {
        Chip(text: text(context), tone: tone, voiceOver: "Flag: \(spoken(context))")
    }
}

extension Array where Element == TaskFlag {
    /// The flags as chips, in their order.
    public func chips(_ context: StudioContext) -> [Chip] {
        map { $0.chip(context) }
    }

    /// What VoiceOver says of them in a row's label, in their order: the words not already in
    /// `said`, as a row that says 'Grant expired' does not say it twice.
    public func spoken(_ context: StudioContext, besides said: [String] = []) -> [String] {
        let known = Set(said.map { $0.lowercased() })
        return map { $0.spoken(context) }.filter { !known.contains($0.lowercased()) }
    }
}

extension PagePresenter {
    /// The console's flags of a task's page, at its head: its signals, its open pull requests
    /// and, In Progress, whether its grant's time is up.
    static func flags(_ task: PageView.TaskPage, context: StudioContext) -> [TaskFlag] {
        TaskFlag.of(
            state: task.state, signals: task.signals, openPrs: task.openPrs, grantExpires: TaskFlag.expiry(of: task.grant),
            now: context.now)
    }
}
