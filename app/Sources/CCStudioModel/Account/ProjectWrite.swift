import CCBoardView
import Foundation

// A new project, or a repository added to one (CC-75): what the Account window proposes, and
// the Studio's confirmation sheet confirms behind Touch ID or the Mac's password, as the person
// signed in, with their session, never a machine's key. One write each, one at a time, never
// sent again: the board makes a project, then a repository in it, which is a board; and this
// Mac is paired with that board only once the person asks for a code and confirms it.

/// One write of a person's projects: what the core's account.write sends, as the sheet says it.
public struct ProjectWrite: Hashable, Sendable {
    public enum Step: Hashable, Sendable {
        /// A new project named `name`. `repo`: the repository the person means to add to it,
        /// which CC offers to add once the board made the project.
        case create(name: String, repo: String)
        /// A repository named `repo` added to the project `project`, by its id, called `projectName`.
        case addRepo(project: String, projectName: String, repo: String)
    }

    public var step: Step
    /// The service's address, where the person is signed in.
    public var base: String

    public init(_ step: Step, base: String) {
        self.step = step
        self.base = base
    }

    /// The service's host, as the sheet names it.
    public var host: String {
        URL(string: base)?.host ?? base
    }

    /// The repository's name, as the person typed it, trimmed.
    public var repo: String {
        switch step {
        case .create(_, let repo), .addRepo(_, _, let repo): repo.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// What the core is asked to send: the action and its fields, the names trimmed as the
    /// board trims them.
    public var params: AccountWrite.Params {
        switch step {
        case .create(let name, _):
            .create(base: base, name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        case .addRepo(let project, _, _):
            .repo(base: base, project: project, repo: repo)
        }
    }

    /// What the Touch ID prompt says, after "CC is trying to".
    public func authenticationReason(as email: String?) -> String {
        let reason =
            switch step {
            case .create(let name, _): "make the project \(name.trimmingCharacters(in: .whitespacesAndNewlines)) at \(host)"
            case .addRepo(let project, _, _): "add the repository \(repo) to \(project) at \(host)"
            }
        guard let email else { return reason }
        return "\(reason) as \(email)"
    }

    // MARK: - The board's addresses

    /// The most characters the board keeps of an address (identity.ts:354).
    public static let addressLength = 40
    /// The most characters a name may have: the core's.
    public static let nameLength = 200

    /// The address the board makes from a name, as it makes it (pow/commitcycle
    /// apps/api/src/routes/identity.ts:348-355, slugify): accents dropped, lower case, every run of
    /// anything but a letter or a digit one dash, none at either end, 40 characters at most.
    public static func address(_ name: String) -> String {
        let plain = String(String.UnicodeScalarView(name.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !(0x300...0x36F).contains($0.value) }))
            .lowercased()
        let lower = Unicode.Scalar("a")...Unicode.Scalar("z")
        let digit = Unicode.Scalar("0")...Unicode.Scalar("9")
        var address = ""
        var dash = false
        for scalar in plain.unicodeScalars {
            if lower.contains(scalar) || digit.contains(scalar) {
                if dash && !address.isEmpty { address.append("-") }
                dash = false
                address.unicodeScalars.append(scalar)
            } else {
                dash = true
            }
        }
        return String(address.prefix(addressLength))
    }

    /// The board `project`/`repo` names, from the project's id and a repository's name: nil
    /// when the repository's name has no address, or the project's id is one of the board's own
    /// routes, which CC reads no board under.
    public static func board(project: String, repo: String) -> BoardName? {
        BoardName(tenant: project, repo: address(repo))
    }

    /// Why CC does not propose a project or a repository named so: nil when it does.
    /// `isRepository`: the name of a repository, which makes the board's second half.
    public static func problem(_ name: String, isRepository: Bool) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let what = isRepository ? "repository" : "project"
        if trimmed.isEmpty { return nil }
        if trimmed.utf16.count > nameLength { return "A \(what)'s name has \(nameLength) characters at most." }
        let address = address(trimmed)
        if address.isEmpty { return "That name has no letters or digits in it, so there is no address to make from it." }
        if !isRepository, BoardName.reservedTenants.contains(address) {
            return "“\(address)” is an address of the board's own: CC reads no board under it. Choose another name."
        }
        return nil
    }
}

/// What a new project or a repository added made, as the board's answer names it (CC-75).
public enum ProjectMade: Hashable, Sendable {
    /// The project the board made: the address it gave it, and its name.
    case project(id: String, name: String)
    /// The repository the board added: the board it makes, and its name.
    case repo(BoardName, name: String)
}

extension ProposedWrite {
    /// A new project, or a repository added to one (CC-75), made by `decider`, the person signed
    /// in, whose session the core sends it with. `board`: the board it asks for, the new
    /// project's address and its repository's.
    public init(board: BoardName, project: ProjectWrite, decider: Decider) {
        self.board = board
        self.kind = .project(project)
        self.decider = decider
        self.timeBox = ProposedWrite.defaultTimeBox
    }

    /// A new project named `name`, with `repo` its first repository, at `base`, as the person
    /// signed in: nil when either name is one CC does not propose (``ProjectWrite/problem(_:isRepository:)``).
    public static func newProject(name: String, repo: String, base: String, as person: SignedInPerson) -> ProposedWrite? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !repo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            ProjectWrite.problem(name, isRepository: false) == nil, ProjectWrite.problem(repo, isRepository: true) == nil,
            let board = ProjectWrite.board(project: ProjectWrite.address(name), repo: repo)
        else { return nil }
        return ProposedWrite(
            board: board, project: ProjectWrite(.create(name: name, repo: repo), base: base),
            decider: .person(email: person.email, ownsOrganization: false))
    }

    /// A repository named `repo` added to the project `project`, called `projectName`, at
    /// `base`, as the person signed in: nil when its name is one CC does not propose, or the
    /// project's id is an address CC reads no board under.
    public static func newRepository(project: String, projectName: String, repo: String, base: String, as person: SignedInPerson)
        -> ProposedWrite?
    {
        newRepository(project: project, projectName: projectName, repo: repo, base: base, decider: .person(email: person.email, ownsOrganization: false))
    }

    static func newRepository(project: String, projectName: String, repo: String, base: String, decider: Decider) -> ProposedWrite? {
        guard !repo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ProjectWrite.problem(repo, isRepository: true) == nil,
            let board = ProjectWrite.board(project: project, repo: repo)
        else { return nil }
        return ProposedWrite(
            board: board, project: ProjectWrite(.addRepo(project: project, projectName: projectName, repo: repo), base: base),
            decider: decider)
    }

    /// The project write: nil for any other write (CC-75).
    public var project: ProjectWrite? {
        guard case .project(let project) = kind else { return nil }
        return project
    }
}

// MARK: - The sheet

/// What a sheet offers once its write ended (CC-75): the next step, which the person chooses,
/// and nothing takes on its own.
public struct WriteSheetOffer: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Proposes the next write: the repository the person named, added to the project made,
        /// which its own sheet confirms behind Touch ID again.
        case propose(ProposedWrite)
        /// Opens Pair a board with this board typed in: the person still asks for a code.
        case pair(BoardName)
    }

    /// 'Add Web to acme-labs…', 'Pair this Mac with acme-labs/web…'; without the names when
    /// they are long, as the status above the button says them.
    public let text: String
    public let voiceOver: String
    public let action: Action

    public init(text: String, voiceOver: String, action: Action) {
        self.text = text
        self.voiceOver = voiceOver
        self.action = action
    }
}

/// The confirmation sheet of a new project or a repository added (CC-75): what it makes, where,
/// and that it goes as the person signed in, never a machine's key; then the board's answer,
/// word for word, and what to do next, which the person chooses.
public enum ProjectSheetPresenter {
    public static func sheet(_ write: ProposedWrite, state: WriteConfirmationState) -> WriteSheet {
        guard let project = write.project else { return WriteSheetPresenter.sheet(write, recorder: nil, state: state) }
        let host = project.host
        let words = words(project, board: write.board)
        var facts = [PageFact(label: "Service", value: host), PageFact(label: "Action", value: words.action)]
        facts += words.facts
        facts.append(PageFact(label: "Sent as", value: AdminSheetPresenter.sentAs(write.decider)))
        let lede = "CC sends this to \(host) once, as you, after \(WriteSheetPresenter.confirmation). Nothing is sent before."
        let status = status(project, write: write, state: state)
        let isOver = state.isOver && state != .cancelled
        var sheet = WriteSheet(
            title: words.title, lede: lede, facts: facts, status: status, confirm: isOver ? nil : words.verb,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending, canCancel: state != .sending,
            voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
        // Touch ID is asked only as the person signed in, whose session it goes with.
        sheet.canConfirm = write.canConfirm
        if case .done(_, let made) = state, let made = made?.project {
            sheet.offer = offer(project, made: made, write: write)
        }
        return sheet
    }

    /// The title, the button, the action and the facts of a write.
    static func words(_ project: ProjectWrite, board: BoardName) -> (title: String, verb: String, action: String, facts: [PageFact]) {
        switch project.step {
        case .create(let typed, let repo):
            let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = ProjectWrite.address(name)
            let repoName = repo.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                "Make the project \(name)?", "Make", "Make a new project",
                [
                    PageFact(label: "Project", value: name),
                    PageFact(label: "Address", value: "\(address), which the board makes from the name: -2 goes after it when another project has it"),
                    PageFact(label: "Owner", value: "You: whoever makes a project owns it"),
                    PageFact(label: "Then", value: "CC offers to add \(repoName) to it, which makes the board \(board): you confirm that too"),
                ]
            )
        case .addRepo(let id, let projectName, _):
            let repo = project.repo
            return (
                "Add \(repo) to \(projectName)?", "Add", "Add a repository to a project",
                [
                    PageFact(label: "Project", value: projectName == id ? id : "\(projectName) (\(id))"),
                    PageFact(label: "Repository", value: repo),
                    PageFact(label: "Board", value: "\(board): the project's address, then the repository's"),
                    PageFact(label: "Then", value: "CC offers to pair this Mac with \(board): it is never paired on its own"),
                ]
            )
        }
    }

    static func status(_ project: ProjectWrite, write: ProposedWrite, state: WriteConfirmationState) -> WriteSheetStatus? {
        let host = project.host
        switch state {
        case .ready(let note):
            return note.map { WriteSheetStatus(tone: .warning, text: $0, detail: nil) }
        case .authenticating:
            return WriteSheetStatus(tone: .busy, text: "Waiting for \(WriteSheetPresenter.confirmation)…", detail: nil)
        case .sending:
            return WriteSheetStatus(tone: .busy, text: "Sending to \(host)…", detail: nil)
        case .done(_, let made):
            switch made?.project {
            case .project(let id, let name)?:
                let asked = write.board.tenant
                let taken = id == asked ? "" : "\(asked) was taken, so the board gave it \(id). "
                return WriteSheetStatus(
                    tone: .success, text: "\(host) made the project \(name), at \(id).",
                    detail: "\(taken)You own it. It has no repository yet, so no board: add \(project.repo) to make one.")
            case .repo(let board, let name)?:
                return WriteSheetStatus(
                    tone: .success, text: "\(host) added \(name) to \(board.tenant): the board \(board).",
                    detail: "This Mac is not paired with it. Pairing asks for a code, which you confirm.")
            case nil:
                return WriteSheetStatus(tone: .success, text: "\(host) did it.", detail: "Settings' Account tab shows it after its next read.")
            }
        case .refused(let http, let message):
            // A session the board no longer takes (CC-37): this Mac is signed out, as for a decision.
            if http == 401, let email = write.decider.email {
                return WriteSheetStatus(
                    tone: .danger, text: "\(host) no longer takes the session of \(email) on this Mac: sign in again to make it.",
                    detail: message)
            }
            return WriteSheetStatus(tone: .danger, text: "\(host) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            return WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: message)
        // A project write is never proposed waiting for a sign-in, nor ends in a change, a
        // credential or a run of cycle.
        case .cancelled, .signIn, .changed, .made, .ran:
            return nil
        }
    }

    /// The most characters of names an offer's button says, so that it fits beside Close on
    /// the sheet, which keeps one size: past it, the button names neither, as the status does.
    static let offerNames = 40

    /// What the sheet offers once the board made the project, or added the repository.
    static func offer(_ project: ProjectWrite, made: ProjectMade, write: ProposedWrite) -> WriteSheetOffer? {
        switch made {
        case .project(let id, let name):
            let repo = project.repo
            // As the person who made the project, whose session the next write goes with too.
            guard write.decider.email != nil,
                let next = ProposedWrite.newRepository(project: id, projectName: name, repo: repo, base: project.base, decider: write.decider)
            else { return nil }
            return WriteSheetOffer(
                text: repo.count + id.count <= offerNames ? "Add \(repo) to \(id)…" : "Add the repository…",
                voiceOver: "Add the repository \(repo) to \(id), which you confirm too", action: .propose(next))
        case .repo(let board, _):
            return WriteSheetOffer(
                text: board.description.count <= offerNames ? "Pair this Mac with \(board)…" : "Pair this Mac with the board…",
                voiceOver: "Pair this Mac with \(board): Pair a board opens with it typed in", action: .pair(board))
        }
    }
}
