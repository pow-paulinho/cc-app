import CCBoardView
import Foundation

// How near a task is to the gate (CC-85), as the app says it: the count, Spec n/5, as the
// console counts it; each answer the spec lacks and each zone the gate would refuse the task
// for, in the gate's own words, which the core takes from its copy of the board's rules; and,
// when nothing is missing, that the gate would accept it now and that the board decides. The
// task's page shows it as a part of its own (``section(_:)``) and the scope form as the person
// types; neither decides anything, and neither keeps a send from going.

/// What a task's page and the scope form show of how near a task is to the gate.
public struct GateReadinessSummary: Equatable, Sendable {
    /// One answer the spec lacks, or one zone the gate would refuse the task for.
    public struct Item: Equatable, Sendable, Identifiable {
        public let id: String
        /// The question the answer gives, as the console's drawer asks it; or the zone.
        public let title: String
        /// The gate's own words.
        public let message: String
        /// A zone's state: its access request waits on its owner, or the zone map does not hold it.
        public let chip: Chip?
        public let voiceOver: String
    }

    /// "Spec 2/5".
    public let score: String
    /// "2/5", beside the part's title.
    public let count: String
    /// "Spec 2 of 5", as VoiceOver says it.
    public let spokenScore: String
    /// Where it stands, in a few words: "2 answers missing", "Waiting for an owner", "Ready for the gate".
    public let headline: String
    public let tone: PageTone
    /// Over the zones, when the spec is complete and some wait on their owner.
    public let itemsHeading: String?
    public let items: [Item]
    /// Under the items: what the board decides, or what the core has not read.
    public let note: String?
    /// What VoiceOver says of it whole.
    public let voiceOver: String

    /// The question each answer gives, as the console's drawer asks it (pow/commitcycle
    /// apps/dashboard/src/lib/board.ts, `FIELD_LABEL`).
    public static func question(_ field: GateReadiness.Gap.Field) -> String {
        switch field {
        case .goal: "What it should do"
        case .nonGoals: "What it must NOT do"
        case .acceptanceCriteria: "How we know it worked"
        case .affectedZones: "Which risky areas it touches"
        }
    }

    /// The part's title, on a task's page and in the scope form.
    public static let title = "Spec for the gate"

    /// Where it stands and what it lacks, in a line: "2 answers missing: What it must NOT do, How
    /// we know it worked". The scope form keeps it in sight as the person types.
    public var brief: String {
        items.isEmpty ? headline : "\(headline): \(items.map(\.title).joined(separator: ", "))"
    }

    /// The gate's own words about one answer: what it says the answer lacks; for the zones, also
    /// what it says of each zone it would refuse the task for. The scope form shows them under
    /// the answer's field.
    public func words(_ field: GateReadiness.Gap.Field) -> [String] {
        let gap = items.filter { $0.id == "gap-\(field.rawValue)" }
        let zones = field == .affectedZones ? items.filter { $0.id.hasPrefix("zone-") } : []
        return (gap + zones).map(\.message)
    }

    /// The line that says the board decides, when nothing the gate asks is missing.
    public static let readyNote = "The gate would accept it now. The board decides, when the task is moved to In Progress."

    public init(_ readiness: GateReadiness.Readiness) {
        count = "\(readiness.score)/\(GateReadiness.Readiness.total)"
        score = "Spec \(count)"
        spokenScore = "Spec \(readiness.score) of \(GateReadiness.Readiness.total)"
        let gaps = readiness.spec.map { gap in
            let question = Self.question(gap.field)
            return Item(id: "gap-\(gap.field.rawValue)", title: question, message: gap.message, chip: nil, voiceOver: "\(question): \(gap.message)")
        }
        let zones = (readiness.zones ?? []).enumerated().map { index, check in
            let chip: Chip? =
                switch check.why {
                case .zone: Chip(text: "Not on the zone map", tone: .warning)
                case .approval: check.request.map { Chip(text: "\($0) waiting", tone: .info, voiceOver: "\($0) waits on the owner") }
                }
            let said = chip.map { "\(check.zone), \($0.voiceOver): \(check.message)" } ?? "\(check.zone): \(check.message)"
            return Item(id: "zone-\(index)-\(check.zone)", title: check.zone, message: check.message, chip: chip, voiceOver: said)
        }
        items = gaps + zones
        let waiting = readiness.waiting.count
        let offMap = (readiness.zones ?? []).count - waiting
        if !gaps.isEmpty {
            headline = gaps.count == 1 ? "1 answer missing" : "\(gaps.count) answers missing"
            tone = .warning
            itemsHeading = nil
        } else if waiting > 0 {
            headline = "Waiting for an owner"
            tone = .warning
            itemsHeading = waiting == 1 ? "A zone waits on its owner" : "\(waiting) zones wait on their owners"
        } else if offMap > 0 {
            headline = offMap == 1 ? "A zone is not on the zone map" : "\(offMap) zones are not on the zone map"
            tone = .warning
            itemsHeading = nil
        } else if readiness.ready {
            headline = "Ready for the gate"
            tone = .success
            itemsHeading = nil
        } else {
            headline = "Not known yet"
            tone = .neutral
            itemsHeading = nil
        }
        note =
            switch readiness.unread {
            case .zones: "The zone map is not read yet, so whether a zone it declares waits on its owner is not known."
            case .requests: "CC has not read where its access requests stand, so whether its owner approved a high-risk zone it declares is not known."
            case .task: "CC has not read this task's own answers yet, so what it holds of those this form leaves as they are is not known."
            case nil: readiness.ready ? Self.readyNote : nil
            }
        let spoken = [spokenScore, headline] + items.map(\.voiceOver) + [note].compactMap { $0 }
        voiceOver = spoken.joined(separator: ". ")
    }

    /// The part of a task's page that says it: beside its heading, the count and where it stands;
    /// under it, each item a row, and the note.
    public func section(id: String = "readiness") -> PageSection {
        var blocks: [PageBlock] = []
        let gaps = items.filter { $0.id.hasPrefix("gap-") }
        let zones = items.filter { $0.id.hasPrefix("zone-") }
        func row(_ item: Item) -> PageRow {
            PageRow(id: item.id, title: item.title, lines: [item.message], chip: item.chip, mark: item.id.hasPrefix("gap-") ? .open : nil, voiceOver: item.voiceOver)
        }
        if !gaps.isEmpty { blocks.append(.rows(gaps.map(row))) }
        if !zones.isEmpty {
            if let itemsHeading { blocks.append(.subheading(itemsHeading)) }
            blocks.append(.rows(zones.map(row)))
        }
        if let note { blocks.append(.text(note)) }
        if blocks.isEmpty { blocks.append(.empty(headline)) }
        return PageSection(id: id, title: Self.title, count: count, chip: Chip(text: headline, tone: tone), blocks: blocks)
    }
}
