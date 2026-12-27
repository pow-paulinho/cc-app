import Foundation

// The lists an owner's administration reads with a person's session (CC-41), as
// core/PROTOCOL.md describes them under "An owner's administration": the members of a board's
// organization, and the machines paired with the board; and the organization's plan (CC-42),
// which the board shows a person and refuses a machine's key. The data only: CCCoreLink makes
// this the `admin.read` method.

/// admin.read: one of a board's lists, read with the person's session.
public enum AdminRead: Sendable {
    /// Which list.
    public enum List: String, Codable, Sendable, CaseIterable, Hashable {
        /// The organization's members.
        case members
        /// The machines paired with the board.
        case machines
        /// The organization's plan (CC-42).
        case entitlement
    }

    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String
        public var list: List

        public init(board: String, list: List) {
            self.board = board
            self.list = list
        }
    }

    /// A member of the organization.
    public struct Member: Codable, Sendable, Equatable, Hashable {
        public enum Role: String, Codable, Sendable, CaseIterable, Hashable {
            case owner, member
        }

        /// Their user id, which a change of their role or their removal names.
        public var userId: String
        public var email: String
        public var role: Role
        /// When they joined, ISO 8601.
        public var joined: String?

        public init(userId: String, email: String, role: Role, joined: String? = nil) {
            self.userId = userId
            self.email = email
            self.role = role
            self.joined = joined
        }

        enum CodingKeys: String, CodingKey {
            case email, role, joined
            case userId = "user_id"
        }
    }

    /// A machine paired with the board, by the id the board gives it: never its key.
    public struct Machine: Codable, Sendable, Equatable, Hashable {
        /// The first 12 hex digits of its key's hash, which revoking it names.
        public var id: String
        public var label: String
        /// The user id of the member who paired it.
        public var pairedBy: String?
        public var pairedAt: String?
        public var lastSeenAt: String?

        public init(id: String, label: String, pairedBy: String? = nil, pairedAt: String? = nil, lastSeenAt: String? = nil) {
            self.id = id
            self.label = label
            self.pairedBy = pairedBy
            self.pairedAt = pairedAt
            self.lastSeenAt = lastSeenAt
        }

        enum CodingKeys: String, CodingKey {
            case id, label
            case pairedBy = "paired_by"
            case pairedAt = "paired_at"
            case lastSeenAt = "last_seen_at"
        }
    }

    /// The organization's plan, as the board answers a person (CC-42).
    public struct Entitlement: Codable, Sendable, Equatable {
        /// The plan, in the board's words.
        public enum Plan: String, Codable, Sendable, CaseIterable, Hashable {
            /// Solo mode, the free tier: an organization that never paid is in it.
            case solo
            /// The Team plan.
            case team
            /// A Team plan not paid again: it opens what Solo mode does.
            case lapsed
        }

        /// One of the Team plan's capabilities, by the board's name, and whether it is open.
        public struct Capability: Codable, Sendable, Equatable, Hashable {
            public var capability: String
            public var open: Bool

            public init(capability: String, open: Bool) {
                self.capability = capability
                self.open = open
            }
        }

        /// The board's banner on a lapse, word for word.
        public struct Notice: Codable, Sendable, Equatable, Hashable {
            public var headline: String
            public var changed: String
            public var unchanged: String
            public var action: String

            public init(headline: String, changed: String, unchanged: String, action: String) {
                self.headline = headline
                self.changed = changed
                self.unchanged = unchanged
                self.action = action
            }
        }

        public var plan: Plan
        /// The Team plan's capabilities, in the board's order, 10 at most.
        public var team: BoardView.Rows<Capability>
        /// What no plan stands in front of, by the board's names, 12 at most.
        public var free: BoardView.Rows<String>
        /// On a lapse only.
        public var notice: Notice?

        public init(plan: Plan, team: BoardView.Rows<Capability>, free: BoardView.Rows<String>, notice: Notice? = nil) {
            self.plan = plan
            self.team = team
            self.free = free
            self.notice = notice
        }
    }

    /// How the read ended.
    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board answered the list.
            case read
            /// No person is signed in: nothing was read.
            case signedOut = "signed_out"
            /// The board refused it, in its own words.
            case refused
            /// No usable answer.
            case failed
        }

        public var board: String
        public var list: List
        public var status: Status
        /// Read, members: the members, 200 at most.
        public var members: BoardView.Rows<Member>?
        /// Read, members: the organization's seats, as the board counts them.
        public var seats: Int?
        /// Read, machines: the machines, 200 at most, the revoked left out.
        public var machines: BoardView.Rows<Machine>?
        /// Read, entitlement: the organization's plan (CC-42).
        public var entitlement: Entitlement?
        /// Refused: the board's HTTP status.
        public var http: Int?
        /// Signed out, refused or failed: what to do, the board's words or the core's.
        public var message: String?

        public init(
            board: String, list: List, status: Status, members: BoardView.Rows<Member>? = nil, seats: Int? = nil,
            machines: BoardView.Rows<Machine>? = nil, entitlement: Entitlement? = nil, http: Int? = nil, message: String? = nil
        ) {
            self.board = board
            self.list = list
            self.status = status
            self.members = members
            self.seats = seats
            self.machines = machines
            self.entitlement = entitlement
            self.http = http
            self.message = message
        }
    }
}
