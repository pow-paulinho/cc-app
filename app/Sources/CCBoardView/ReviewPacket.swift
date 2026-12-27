import Foundation

// What the board saw of a task's hand-in (CC-51), as core/PROTOCOL.md describes it under
// "What the board saw": the board's review packet, which rides in the dossier a task's page
// already reads. The data only: the app shows it, and its labels decide nothing.

extension PageView {
    /// How the board knows a file of the hand-in's diff.
    public enum FileLabel: String, Codable, Sendable, CaseIterable {
        /// An event of the task's own, or of another task on the board, stands behind it.
        case observed
        /// Only the agent said so.
        case asserted
    }

    /// One file of the diff the board recorded at the hand-in.
    public struct PacketFile: Codable, Sendable, Equatable {
        public var path: String
        /// The board's status of it: A, M, D and the rest.
        public var status: String
        /// The zone the path landed in; nil when it landed in none.
        public var zone: String?
        /// The mode the task declared that zone in; nil when it did not declare it.
        public var declared: BoardView.Mode?
        public var label: FileLabel
        /// How many of the task's tool calls touched it.
        public var events: Int

        public init(path: String, status: String, zone: String? = nil, declared: BoardView.Mode? = nil, label: FileLabel, events: Int = 0) {
            self.path = path
            self.status = status
            self.zone = zone
            self.declared = declared
            self.label = label
            self.events = events
        }
    }

    /// What the hand-in claims for a criterion the task does not have, by the number it gave.
    public struct OrphanClaim: Codable, Sendable, Equatable {
        public var n: Int
        public var claim: String

        public init(n: Int, claim: String) {
            self.n = n
            self.claim = claim
        }
    }

    /// An amendment of the ask: when, by whom, and the board's words for it.
    public struct Amendment: Codable, Sendable, Equatable {
        /// ISO 8601.
        public var at: String?
        public var by: String?
        /// 'Ask amended — the goal was "…"'.
        public var reason: String

        public init(at: String? = nil, by: String? = nil, reason: String) {
            self.at = at
            self.by = by
            self.reason = reason
        }
    }

    /// The board's review packet, as a task's page carries it: what the console's "What the
    /// board saw" shows that the rest of the page does not. Its plan is the page's own `plan`,
    /// and its criteria's labels are the criteria's checks and evidence.
    public struct ReviewPacket: Codable, Sendable, Equatable {
        /// Whether the hook watched the task at all: no file reads observed from its own events if not.
        public var watched: Bool
        /// False in memory mode, where zones are placed, not judged.
        public var zonesJudged: Bool
        /// The diff, the files the console flags first: asserted, or in a zone the task did not declare.
        public var files: Rows<PacketFile>
        /// How many of the diff's files read asserted, shown or not.
        public var asserted: Int
        /// The files nothing witnessed.
        public var unwitnessed: Int
        /// The tool calls the hook let through unwatched.
        public var unwatched: Int
        public var orphanClaims: Rows<OrphanClaim>
        /// The newest amendments, in the order the board wrote them.
        public var amended: Rows<Amendment>
        /// The decisions the task cites: D-69.
        public var decisions: Rows<String>

        public init(
            watched: Bool = true, zonesJudged: Bool = true, files: Rows<PacketFile> = .init(rows: []), asserted: Int = 0,
            unwitnessed: Int = 0, unwatched: Int = 0, orphanClaims: Rows<OrphanClaim> = .init(rows: []),
            amended: Rows<Amendment> = .init(rows: []), decisions: Rows<String> = .init(rows: [])
        ) {
            self.watched = watched
            self.zonesJudged = zonesJudged
            self.files = files
            self.asserted = asserted
            self.unwitnessed = unwitnessed
            self.unwatched = unwatched
            self.orphanClaims = orphanClaims
            self.amended = amended
            self.decisions = decisions
        }

        enum CodingKeys: String, CodingKey {
            case watched, files, asserted, unwitnessed, unwatched, amended, decisions
            case zonesJudged = "zones_judged"
            case orphanClaims = "orphan_claims"
        }
    }
}
