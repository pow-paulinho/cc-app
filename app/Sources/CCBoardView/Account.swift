import Foundation

// Who the person signed in at the board's service is, and a project or a repository made as
// them (CC-75), as core/PROTOCOL.md describes them under "Who you are, and a new project or
// repository". The data only: CCCoreLink makes these the `account.read` and `account.write`
// methods. A project is what the board calls an organization: the tenant of its boards.

/// account.read: who the person signed in at a service is, read with their session.
public enum AccountRead: Sendable {
    public struct Params: Codable, Sendable, Hashable {
        /// The service's address, such as https://dash.commitcycle.com.
        public var base: String

        public init(base: String) {
            self.base = base
        }
    }

    /// A repository of a project: the board `<project>/<id>`.
    public struct Repo: Codable, Sendable, Hashable {
        public var id: String
        /// What the board shows for it: its id when it keeps no other name.
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// A project the person belongs to, with their role in it and its repositories.
    public struct Project: Codable, Sendable, Equatable {
        /// Its id: the tenant of its boards.
        public var id: String
        /// What the board shows for it: its id when it keeps no other name.
        public var name: String
        public var role: AdminRead.Member.Role
        /// Its repositories, in the order the board made them, 50 at most.
        public var repos: BoardView.Rows<Repo>

        public init(id: String, name: String, role: AdminRead.Member.Role, repos: BoardView.Rows<Repo>) {
            self.id = id
            self.name = name
            self.role = role
            self.repos = repos
        }
    }

    /// How the read ended.
    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The board answered who the session is.
            case read
            /// No session is held for the service, or the board no longer takes it.
            case signedOut = "signed_out"
            /// The board refused it, in its own words.
            case refused
            /// No usable answer.
            case failed
        }

        public var status: Status
        /// Read: the person's address.
        public var email: String?
        /// Read: their projects, in the order the board made them, 50 at most.
        public var projects: BoardView.Rows<Project>?
        /// Read: when the board answered, ISO 8601. The core answers the same read again for 30
        /// seconds.
        public var readAt: String?
        /// Refused: the board's HTTP status.
        public var http: Int?
        /// Signed out, refused or failed: the core's words or the board's.
        public var message: String?

        public init(
            status: Status, email: String? = nil, projects: BoardView.Rows<Project>? = nil, readAt: String? = nil, http: Int? = nil,
            message: String? = nil
        ) {
            self.status = status
            self.email = email
            self.projects = projects
            self.readAt = readAt
            self.http = http
            self.message = message
        }

        enum CodingKeys: String, CodingKey {
            case status, email, projects, http, message
            case readAt = "read_at"
        }
    }
}

/// account.write: a new project, or a repository added to one, as the person signed in at a
/// service, once they confirmed it. The core sends it once, one at a time with every write.
public enum AccountWrite: Sendable {
    public enum Action: String, Codable, Sendable, CaseIterable, Hashable {
        /// A new project: `POST /v1/projects`.
        case projectCreate = "project.create"
        /// A repository added to a project: `POST /v1/projects/<project>/repos`.
        case projectRepo = "project.repo"
    }

    /// The action's fields: `name` for a project; `project` and `repo` for a repository.
    public struct Fields: Codable, Sendable, Hashable {
        /// A project's name, as the person typed it.
        public var name: String?
        /// The project a repository is added to, by its id.
        public var project: String?
        /// The repository's name, as the person typed it: the board makes its id from it.
        public var repo: String?

        public init(name: String? = nil, project: String? = nil, repo: String? = nil) {
            self.name = name
            self.project = project
            self.repo = repo
        }
    }

    public struct Params: Codable, Sendable, Hashable {
        public var base: String
        public var action: Action
        public var fields: Fields

        public init(base: String, action: Action, fields: Fields) {
            self.base = base
            self.action = action
            self.fields = fields
        }

        /// A new project named `name`, at `base`.
        public static func create(base: String, name: String) -> Params {
            Params(base: base, action: .projectCreate, fields: Fields(name: name))
        }

        /// A repository named `repo` added to the project `project`, at `base`.
        public static func repo(base: String, project: String, repo: String) -> Params {
            Params(base: base, action: .projectRepo, fields: Fields(project: project, repo: repo))
        }
    }

    /// The project the board made: its id, the address it gave it, and its name.
    public struct Project: Codable, Sendable, Hashable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// The repository the board added: the board `<project>/<id>`, and its name.
    public struct Repo: Codable, Sendable, Hashable {
        public var project: String
        public var id: String
        public var name: String

        public init(project: String, id: String, name: String) {
            self.project = project
            self.id = id
            self.name = name
        }
    }

    /// How the write ended.
    public struct Answer: Codable, Sendable, Hashable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case done, refused, failed
        }

        public var action: Action
        public var status: Status
        /// Done, a project: what the board made.
        public var project: Project?
        /// Done, a repository: what the board added.
        public var repo: Repo?
        /// Refused: the board's HTTP status.
        public var http: Int?
        /// Refused or failed: the board's words, whole, or the core's.
        public var message: String?
        /// Refused: the board's words field by field, when it gave them so.
        public var failures: [BoardWrite.Failure]?
        /// Failed: whether it left the Mac, so that the board may have done it.
        public var sent: Bool?

        public init(
            action: Action, status: Status, project: Project? = nil, repo: Repo? = nil, http: Int? = nil, message: String? = nil,
            failures: [BoardWrite.Failure]? = nil, sent: Bool? = nil
        ) {
            self.action = action
            self.status = status
            self.project = project
            self.repo = repo
            self.http = http
            self.message = message
            self.failures = failures
            self.sent = sent
        }
    }
}
