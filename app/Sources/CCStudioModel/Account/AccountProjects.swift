import CCBoardView
import Foundation

// The Account window's projects (CC-75): who the person is as the board holds them now, read
// with their session while the window shows: each project, their role in it and its
// repositories, the boards this Mac is paired with marked; and the form that proposes a new
// project or a repository, which the Studio's sheet confirms behind Touch ID or the Mac's
// password, as every write is. A project is what the board calls an organization: the first
// half of its boards' addresses.

/// The person's projects, as the window holds them.
public struct AccountProjects: Equatable, Sendable {
    /// The last list the board answered: nil until one came.
    public var projects: [AccountRead.Project]?
    /// The projects the board did not list, past the 50 the core passes on.
    public var leftOut: Int
    /// When the board answered the list.
    public var readAt: Date?
    /// A read is on its way.
    public var isReading: Bool
    /// How the last read went, when it did not: the core's words or the board's.
    public var note: AccountNote?
    /// What the person is typing, before CC proposes it: nil while the list shows.
    public var form: AccountForm?

    public init(
        projects: [AccountRead.Project]? = nil, leftOut: Int = 0, readAt: Date? = nil, isReading: Bool = false, note: AccountNote? = nil,
        form: AccountForm? = nil
    ) {
        self.projects = projects
        self.leftOut = leftOut
        self.readAt = readAt
        self.isReading = isReading
        self.note = note
        self.form = form
    }
}

/// A new project or a repository as the person types it, before CC proposes it.
public struct AccountForm: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A new project: its name, and its first repository's.
        case newProject
        /// A repository added to the project `project`, by its id, called `name`.
        case newRepository(project: String, name: String)
    }

    public var kind: Kind
    /// A new project's name, as typed.
    public var name: String
    /// The repository's name, as typed.
    public var repo: String
    /// Proposed: its sheet waits in CC's window, and the form waits for it to close.
    public var isProposed: Bool
    /// How the last proposal ended, when the board did not do it: its words, or the core's.
    public var note: AccountNote?

    public init(kind: Kind, name: String = "", repo: String = "", isProposed: Bool = false, note: AccountNote? = nil) {
        self.kind = kind
        self.name = name
        self.repo = repo
        self.isProposed = isProposed
        self.note = note
    }
}

/// A repository of a project, in the list: a board, marked when this Mac is paired with it.
public struct AccountRepoRow: Equatable, Sendable, Identifiable {
    /// 'pow/cc-app', or the project's id and the repository's when CC reads no board there.
    public let id: String
    public let title: String
    /// The repository's name, when the board shows one other than its id; or why CC reads no
    /// board there.
    public let detail: String?
    /// 'Paired', on the boards this Mac holds a key for.
    public let chip: Chip?
    public let voiceOver: String
}

/// A project in the list: its name, the person's role, its address and its repositories.
public struct AccountProjectRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// 'Owner' or 'Member'.
    public let chip: Chip
    public let lines: [String]
    public let repos: [AccountRepoRow]
    /// Add a repository…: nil when CC reads no board under the project's address.
    public let add: AccountButton?
    public let voiceOver: String
}

/// The window's projects part: the list, or the form of a new project or repository.
public struct AccountProjectsPart: Equatable, Sendable {
    public let title: String
    /// Under the title: what a project is and when the board answered; or what the form does.
    public let lede: String
    public let rows: [AccountProjectRow]
    /// The form's fields: a new project's name and first repository, or a repository's name.
    public let fields: [AccountField]
    /// Reading, why there is no list or why the form cannot go on, or how the last proposal ended.
    public let status: WriteSheetStatus?
    /// New project… and Read again; or the form's button, which Return presses, and Cancel.
    public let buttons: [AccountButton]
}

extension AccountPresenter {
    /// The window's title over the list.
    static let projectsTitle = "Your projects"

    /// The projects part of the signed-in window. `paired`: the boards this Mac holds a key for.
    static func projectsPart(_ projects: AccountProjects, paired: Set<BoardName>, host: String, context: StudioContext) -> AccountProjectsPart {
        if let form = projects.form { return formPart(form, projects: projects.projects ?? [], host: host) }
        let readAgain = AccountButton(
            text: "Read again", voiceOver: "Read your projects again", action: .readProjects, role: .outline, isEnabled: !projects.isReading)
        let new = AccountButton(
            text: "New project…", voiceOver: "Make a new project, which you confirm behind \(WriteSheetPresenter.confirmation)",
            action: .newProject, role: .outline)
        var lede = "Each project is the first half of its boards' addresses."
        if let at = projects.readAt { lede += " Read from \(host) \(StudioPresenter.ago(at, context: context))." }
        guard let list = projects.projects else {
            let status =
                projects.note.map(status) ?? WriteSheetStatus(tone: .busy, text: "Reading your projects at \(host)…", detail: nil)
            return AccountProjectsPart(
                title: projectsTitle, lede: lede, rows: [], fields: [], status: status,
                buttons: projects.isReading ? [] : [readAgain])
        }
        var status = projects.note.map(status)
        if status == nil, list.isEmpty {
            status = WriteSheetStatus(
                tone: .neutral, text: "You belong to no project yet.", detail: "Make one: you own it, and its repositories are its boards.")
        } else if status == nil, projects.leftOut > 0 {
            status = WriteSheetStatus(
                tone: .neutral, text: "\(host) lists \(list.count + projects.leftOut) projects of yours: CC shows the first \(list.count).",
                detail: nil)
        }
        return AccountProjectsPart(
            title: projectsTitle, lede: lede, rows: list.map { row($0, paired: paired) }, fields: [], status: status,
            buttons: [new, readAgain])
    }

    static func row(_ project: AccountRead.Project, paired: Set<BoardName>) -> AccountProjectRow {
        let owner = project.role == .owner
        let readable = BoardName(tenant: project.id, repo: "x") != nil
        var lines: [String] = []
        if project.name != project.id { lines.append("Its address: \(project.id)") }
        if project.repos.rows.isEmpty, project.repos.leftOut == 0 { lines.append("No repository yet, so no board.") }
        if project.repos.leftOut > 0 { lines.append("And \(project.repos.leftOut) more repositories than CC shows here.") }
        if !readable { lines.append("CC reads no board under \(project.id): it is an address of the board's own.") }
        let repos = project.repos.rows.map { repo -> AccountRepoRow in
            let board = BoardName(tenant: project.id, repo: repo.id)
            let title = board?.description ?? "\(project.id)/\(repo.id)"
            let isPaired = board.map { paired.contains($0) } ?? false
            let detail = repo.name == repo.id ? nil : repo.name
            let chip = isPaired ? Chip(text: "Paired", tone: .success, voiceOver: "This Mac is paired with it") : nil
            let voiceOver = [title, detail, isPaired ? "Paired with this Mac" : "Not paired with this Mac"].compactMap { $0 }
                .joined(separator: ". ")
            return AccountRepoRow(id: title, title: title, detail: detail, chip: chip, voiceOver: voiceOver)
        }
        let add =
            readable
            ? AccountButton(
                text: "Add a repository…", voiceOver: "Add a repository to \(project.name), which makes a board",
                action: .newRepository(project: project.id), role: .outline)
            : nil
        let role = owner ? "Owner" : "Member"
        let count = project.repos.rows.count + project.repos.leftOut
        let voiceOver = ([project.name, "You are its \(role.lowercased())"] + lines + ["\(count) \(count == 1 ? "repository" : "repositories")"])
            .joined(separator: ". ")
        return AccountProjectRow(
            id: project.id, title: project.name, chip: Chip(text: role, tone: owner ? .primary : .neutral), lines: lines, repos: repos,
            add: add, voiceOver: voiceOver)
    }

    // MARK: - The form

    static func formPart(_ form: AccountForm, projects: [AccountRead.Project], host: String) -> AccountProjectsPart {
        let enabled = !form.isProposed
        var fields: [AccountField] = []
        let title: String
        let lede: String
        let propose: String
        let ready: Bool
        switch form.kind {
        case .newProject:
            title = "New project"
            lede =
                "You own the projects you make. Name it and its first repository: CC proposes the project, then the repository, each confirmed behind \(WriteSheetPresenter.confirmation)."
            let address = ProjectWrite.address(form.name)
            let nameProblem = ProjectWrite.problem(form.name, isRepository: false)
            let repoProblem = ProjectWrite.problem(form.repo, isRepository: true)
            fields.append(
                AccountField(
                    kind: .projectName, label: "Project", value: form.name, prompt: "Acme", isEnabled: enabled,
                    voiceOver: "The project's name. The board makes its address from it", hint: nameProblem ?? nameHint(address),
                    isWrong: nameProblem != nil))
            let board = address.isEmpty || nameProblem != nil ? nil : ProjectWrite.board(project: address, repo: form.repo)
            fields.append(
                AccountField(
                    kind: .repository, label: "First repository", value: form.repo, prompt: "web", isEnabled: enabled,
                    voiceOver: "The name of the project's first repository, which makes its board",
                    hint: repoProblem ?? board.map { "Its board will be \($0)." } ?? "A board lives at project/repository.",
                    isWrong: repoProblem != nil))
            propose = "Make the project…"
            ready = !form.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && nameProblem == nil && repoProblem == nil
                && board != nil
        case .newRepository(let project, let name):
            title = "Add a repository to \(name)"
            lede =
                "A repository makes a board, \(project)/<repository>. CC proposes it, confirmed behind \(WriteSheetPresenter.confirmation), and offers to pair this Mac with the board after."
            let problem = ProjectWrite.problem(form.repo, isRepository: true) ?? taken(form.repo, in: project, projects: projects)
            let board = ProjectWrite.board(project: project, repo: form.repo)
            fields.append(
                AccountField(
                    kind: .repository, label: "Repository", value: form.repo, prompt: "web", isEnabled: enabled,
                    voiceOver: "The repository's name, which makes the board's address",
                    hint: problem ?? board.map { "Its board will be \($0)." } ?? "The board makes its address from the name.",
                    isWrong: problem != nil))
            propose = "Add the repository…"
            ready = problem == nil && board != nil && !form.repo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var status = form.note.map(status)
        if form.isProposed {
            status = WriteSheetStatus(
                tone: .busy, text: "Waiting for you in CC's window: confirm it there, or cancel it.",
                detail: "Nothing is sent to \(host) before you confirm it.")
        }
        return AccountProjectsPart(
            title: title, lede: lede, rows: [], fields: fields, status: status,
            buttons: [
                AccountButton(text: propose, action: .proposeProject, role: .primary, isEnabled: ready && enabled),
                AccountButton(text: "Cancel", voiceOver: "Cancel, and send nothing", action: .closeForm, role: .outline, isEnabled: enabled),
            ])
    }

    static func nameHint(_ address: String) -> String {
        address.isEmpty ? "The board makes its address from the name." : "Its address will be \(address), or \(address)-2 if another project has it."
    }

    /// The board's own refusal, before anything is sent: a repository the project has already.
    public static func taken(_ repo: String, in project: String, projects: [AccountRead.Project]) -> String? {
        let address = ProjectWrite.address(repo)
        guard !address.isEmpty, let held = projects.first(where: { $0.id == project }),
            held.repos.rows.contains(where: { $0.id == address })
        else { return nil }
        return "\(project) has a repository called \(address) already."
    }
}

extension AccountForm {
    /// The write the form proposes, as `person` at `base`: nil while a name is missing or is one
    /// CC does not propose, or while it names a repository `projects` says the project has
    /// already, which the board would refuse. What the form's button says, the flow does.
    public func write(base: String, as person: SignedInPerson, projects: [AccountRead.Project]) -> ProposedWrite? {
        switch kind {
        case .newProject:
            return .newProject(name: name, repo: repo, base: base, as: person)
        case .newRepository(let project, let projectName):
            guard AccountPresenter.taken(repo, in: project, projects: projects) == nil else { return nil }
            return .newRepository(project: project, projectName: projectName, repo: repo, base: base, as: person)
        }
    }
}

extension SessionStore {
    /// Keeps who the person is now, with the session the store holds for them, in place of what
    /// it kept (CC-75): their projects and roles as the board last read them.
    public func update(_ person: SignedInPerson) throws {
        try save(person, session: try session(base: person.base))
    }
}

extension SignedInPerson {
    /// The person with their projects and roles as the board read them now (CC-75): nil when they
    /// are what CC holds already, or the board listed more than CC passes on.
    public func reading(_ projects: [AccountRead.Project], leftOut: Int) -> SignedInPerson? {
        guard leftOut == 0 else { return nil }
        let memberships = projects.map { Membership(organization: $0.id, isOwner: $0.role == .owner) }
        guard memberships != self.memberships else { return nil }
        var person = self
        person.memberships = memberships
        return person
    }
}
