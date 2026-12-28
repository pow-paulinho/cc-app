import CCBoardView
import Foundation

// A move of a task a person proposed from its page (CC-40): start, pause, cancel, hand in,
// renew the grant, send back, check a criterion or close. What the page read of the task
// rides with it, and what the person types into the confirmation sheet, a reason, a note, a
// branch or the evidence, is kept here until Touch ID or the Mac's password confirms it. The
// sheet sends it once, as every write goes (WriteConfirmation.swift); nothing here sends, and
// no move starts a session or types into anything.

/// A move of one task, proposed from its page, with what the sheet asks for.
public struct TaskMove: Hashable, Sendable {
    /// Which move.
    public enum Step: Hashable, Sendable {
        /// Todo to In Progress, through the gate.
        case start
        /// In Progress to Todo.
        case pause
        /// Triage, Todo or In Progress to Canceled.
        case cancel
        /// In Progress to In Review.
        case handIn
        /// The grant's time again.
        case renew
        /// In Review back to In Progress.
        case sendBack
        /// A criterion, by its place from 1, checked, or checked no more: a reviewer's act.
        case check(criterion: Int, checked: Bool)
        /// In Review to Done, through the closing gate: a reviewer's act.
        case close

        /// Whether it is a reviewer's, which the board refuses to a machine key.
        public var isReviewers: Bool {
            switch self {
            case .check, .close: true
            case .start, .pause, .cancel, .handIn, .renew, .sendBack: false
            }
        }
    }

    /// What the sheet lets the person type: its fields' keys.
    public enum Field: String, Hashable, Sendable, CaseIterable {
        case reason, note, branch, checkout, evidence, override
    }

    public var step: Step
    /// The task's id, as `CC-14`.
    public var task: String
    public var title: String?
    /// The task's state as the page read it.
    public var state: String

    /// What the page read of the task that the sheet says: the branch it is bound to, the
    /// branch the gate would derive, when its grant ends, its quality gate, a criterion's
    /// words, and how many criteria are checked.
    public var context: Context

    /// What the person typed, kept as typed: the sheet sends it trimmed.
    public var reason = ""
    public var note = ""
    /// A start's branch: the task's own, or the one the gate derives, until the person changes it.
    public var branch = ""
    public var checkout = ""
    /// A close's links, one a line.
    public var evidence = ""
    /// A close's override, once the closing gate asked for one.
    public var override = ""

    /// CC-62: which way a close or a send-back goes, and since CC-83 a hand-in: as cycle in the
    /// task's own worktree, to the board and why, or not settled while the core looks
    /// (TaskMoveWay.swift). nil, to the board, as every move went since CC-40.
    public var way: Way?

    /// What the page read of the task, for the sheet's words.
    public struct Context: Hashable, Sendable {
        /// The branch the task is bound to, when it has one.
        public var branch: String?
        /// When the grant ends, when the task holds one.
        public var grantEnds: Date?
        /// The task's quality gate, when it has one other than none.
        public var qualityGate: String?
        /// A check's criterion, in its words.
        public var criterion: String?
        /// The task's criteria, and how many a person checked.
        public var criteria = 0
        public var checked = 0
        /// The closing gate asked for an override: its refusal said files avoided the hook.
        public var asksForOverride = false
        /// The closing gate's refusal that asked for it, in the board's words; or, for a cancel the
        /// board takes only from a person, its refusal of the machine key (CC-74).
        public var refusal: String?
        /// CC-74: the board refused this cancel with the machine key as a person's to make, and
        /// changed nothing: it goes again only as the person signed in, once they confirm it.
        public var asPerson = false
        /// The page's locale and time zone, for the times the sheet says.
        public var locale: Locale
        public var timeZone: TimeZone

        public init(
            branch: String? = nil, grantEnds: Date? = nil, qualityGate: String? = nil, criterion: String? = nil, criteria: Int = 0,
            checked: Int = 0, asksForOverride: Bool = false, refusal: String? = nil, asPerson: Bool = false,
            locale: Locale = Locale(identifier: "en_US_POSIX"), timeZone: TimeZone = TimeZone(identifier: "UTC") ?? .current
        ) {
            self.branch = branch
            self.grantEnds = grantEnds
            self.qualityGate = qualityGate
            self.criterion = criterion
            self.criteria = criteria
            self.checked = checked
            self.asksForOverride = asksForOverride
            self.refusal = refusal
            self.asPerson = asPerson
            self.locale = locale
            self.timeZone = timeZone
        }
    }

    public init(step: Step, task: String, title: String? = nil, state: String, context: Context) {
        self.step = step
        self.task = task
        self.title = title
        self.state = state
        self.context = context
        if step == .start { branch = context.branch ?? "" }
    }

    // MARK: What the sheet asks for

    /// The fields the sheet shows for this move, in order.
    public var fields: [Field] {
        switch step {
        case .start: [.branch, .checkout]
        case .pause, .cancel, .sendBack: [.reason]
        case .handIn: [.note]
        case .renew, .check: []
        // CC-62: run as cycle, a close may give an override from the start, for cycle to pass on.
        case .close: context.asksForOverride || runsCycle ? [.evidence, .override] : [.evidence]
        }
    }

    /// What the person typed into `field`.
    public func text(of field: Field) -> String {
        switch field {
        case .reason: reason
        case .note: note
        case .branch: branch
        case .checkout: checkout
        case .evidence: evidence
        case .override: override
        }
    }

    /// The same move with `text` typed into `field`.
    public mutating func set(_ field: Field, _ text: String) {
        switch field {
        case .reason: reason = text
        case .note: note = text
        case .branch: branch = text
        case .checkout: checkout = text
        case .evidence: evidence = text
        case .override: override = text
        }
    }

    /// Whether `field` must say something before the move can go.
    public func isRequired(_ field: Field) -> Bool {
        switch field {
        case .reason, .note: true
        case .evidence: context.qualityGate != nil
        case .override: context.asksForOverride
        case .branch, .checkout: false
        }
    }

    /// What is wrong with what was typed into `field`, in a line that names the fix; nil when
    /// nothing is, an empty required field included: the sheet says what it asks for instead.
    public func problem(_ field: Field) -> String? {
        let text = text(of: field).trimmingCharacters(in: .whitespacesAndNewlines)
        // Each text is counted as the core and the board count it, in UTF-16 code units (CC-83's
        // note; the rest, CC-86): a character outside the first plane, as most emoji, counts two.
        switch field {
        case .reason:
            return text.utf16.count > BoardWrite.moveReasonLength ? "At most \(BoardWrite.moveReasonLength) characters: one line." : nil
        case .note:
            return text.utf16.count > BoardWrite.moveNoteLength ? "At most \(BoardWrite.moveNoteLength) characters: the most the board keeps." : nil
        case .branch:
            if text.utf16.count > BoardWrite.moveBranchLength { return "At most \(BoardWrite.moveBranchLength) characters." }
            return text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
                ? "A branch name has no spaces." : nil
        case .checkout:
            if text.isEmpty { return nil }
            if text.utf16.count > BoardWrite.moveCheckoutLength { return "At most \(BoardWrite.moveCheckoutLength) characters." }
            if text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return "A folder's path is one line." }
            return text.hasPrefix("/") ? nil : "A path from the root, as /Users/you/cc-app."
        case .evidence:
            let links = Self.links(text)
            if links.count > BoardWrite.closeEvidenceCount { return "At most \(BoardWrite.closeEvidenceCount) links." }
            let bad = links.first { !Self.isLink($0) }
            return bad.map { "\"\($0.prefix(60))\" is not a link: each line starts with https://." }
        case .override:
            if text.utf16.count > BoardWrite.overrideLength { return "At most \(BoardWrite.overrideLength) characters." }
            let words = text.split(whereSeparator: { $0.isWhitespace }).count
            return !text.isEmpty && words < 4 ? "At least four words a reader of the record can weigh." : nil
        }
    }

    /// Whether everything the move needs is typed, and nothing typed is wrong.
    public var isComplete: Bool {
        fields.allSatisfy { field in
            problem(field) == nil
                && (!isRequired(field) || !text(of: field).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// The links of a close's evidence: one a line, or apart by spaces, none empty.
    static func links(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func isLink(_ text: String) -> Bool {
        guard text.utf16.count <= BoardWrite.closeEvidenceLength, let scheme = text.split(separator: ":").first?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && text.lowercased().hasPrefix("\(scheme)://") && text.count > scheme.count + 3
    }

    // MARK: What is sent

    /// The move's typed fields, as the core takes them: texts trimmed, a branch and a checkout
    /// left out when empty.
    public var move: BoardWrite.Move {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func given(_ text: String) -> String? { trimmed(text).isEmpty ? nil : trimmed(text) }
        switch step {
        case .start: return .start(task: task, branch: given(branch), checkout: given(checkout))
        case .pause: return .pause(task: task, reason: trimmed(reason))
        // CC-74: as the person, once the board refused the machine key as a person's to make.
        case .cancel:
            return context.asPerson ? .cancelAsPerson(task: task, reason: trimmed(reason)) : .cancel(task: task, reason: trimmed(reason))
        case .handIn: return .handIn(task: task, note: trimmed(note))
        case .renew: return .renew(task: task)
        case .sendBack: return .sendBack(task: task, reason: trimmed(reason))
        case .check(let criterion, let checked): return .check(task: task, criterion: criterion, checked: checked)
        case .close: return .close(task: task, evidence: Self.links(evidence), override: context.asksForOverride ? given(override) : nil)
        }
    }

    /// What the core is asked to send on `board`.
    public func params(board: BoardName) -> BoardWrite.Params {
        BoardWrite.Params(board: board.description, fields: .move(move))
    }

    /// What the system's Touch ID prompt says CC is trying to do, after "CC is trying to".
    public func authenticationReason(board: BoardName) -> String {
        switch step {
        case .start: "start \(task) on \(board)"
        case .pause: "pause \(task) on \(board)"
        case .cancel: "cancel \(task) on \(board)"
        case .handIn: "hand in \(task) on \(board)"
        case .renew: "renew the grant of \(task) on \(board)"
        case .sendBack: "send back \(task) on \(board)"
        case .check(let criterion, let checked): "\(checked ? "check" : "uncheck") criterion \(criterion) of \(task) on \(board)"
        case .close: "close \(task) on \(board)"
        }
    }

    // MARK: The gate's branch

    /// The branch the gate binds a start to when none is named: the task's own, or
    /// `task/<id>-<slug of the title>` (`spike/` for a spike), as gate.ts:604-605 derives it.
    public static func derivedBranch(id: String, title: String, mode: PageView.TaskMode, branch: String?) -> String {
        if let branch, !branch.isEmpty { return branch }
        return "\(mode == .spike ? "spike" : "task")/\(id)-\(slug(title))"
    }

    /// The gate's slug of a title (gate.ts:330, `branchSlug`): without accents, lowercase, runs
    /// of anything but a-z and 0-9 as one hyphen, none at either end, cut to 40 characters.
    public static func slug(_ title: String) -> String {
        let plain = title.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }
        var slug = ""
        var gap = false
        for scalar in String(String.UnicodeScalarView(plain)).lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if gap, !slug.isEmpty { slug.append("-") }
                slug.unicodeScalars.append(scalar)
                gap = false
            } else {
                gap = true
            }
        }
        return String(slug.prefix(40))
    }
}
