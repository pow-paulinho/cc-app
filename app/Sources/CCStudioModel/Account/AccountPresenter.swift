import Foundation

// The Account window (CC-37): sign in with an emailed code, see who is signed in, sign out,
// and the person's sessions, each but this Mac's with Revoke; and since CC-75 their projects,
// as the board holds them now, with a new project or repository (AccountProjects.swift). The
// presenter decides every word and which buttons work, from the window's phase; the view lays
// them out.

/// One of the person's sessions, as the board lists it: never its token.
public struct AccountSession: Equatable, Sendable, Identifiable {
    public var id: String
    /// What signed in: mac, console, the CLI's label; nil when the board kept none.
    public var label: String?
    public var createdAt: Date?
    public var expiresAt: Date?
    public var lastSeenAt: Date?
    /// The session this Mac holds.
    public var current: Bool

    public init(id: String, label: String?, createdAt: Date?, expiresAt: Date?, lastSeenAt: Date?, current: Bool) {
        self.id = id
        self.label = label
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.lastSeenAt = lastSeenAt
        self.current = current
    }
}

/// A line under the window's fields: what happened, in CC's words, and the board's own under it.
public struct AccountNote: Equatable, Sendable {
    public var tone: WriteSheetStatus.Tone
    public var text: String
    public var detail: String?

    public init(tone: WriteSheetStatus.Tone, text: String, detail: String? = nil) {
        self.tone = tone
        self.text = text
        self.detail = detail
    }
}

/// A code the board mailed, and what the person typed of it.
public struct CodeSent: Equatable, Sendable {
    public var email: String
    /// When the board answered that it sent it: the code lasts 10 minutes from about then.
    public var sentAt: Date
    /// Where the mail comes from, when the board said.
    public var from: String?
    public var code: String
    public var note: AccountNote?

    public init(email: String, sentAt: Date, from: String? = nil, code: String = "", note: AccountNote? = nil) {
        self.email = email
        self.sentAt = sentAt
        self.from = from
        self.code = code
        self.note = note
    }

    /// Whether the code's 10 minutes are over at `now`.
    public func isExpired(at now: Date) -> Bool {
        now.timeIntervalSince(sentAt) >= SignedInPerson.codeLifetime
    }
}

/// The person's sessions, as the window holds them.
public enum AccountSessions: Equatable, Sendable {
    /// Asked of the board, and not answered yet.
    case reading
    /// The board's list. `revoking`: the session whose revoke is on its way. `note`: how the
    /// last revoke went, when it did not.
    case listed([AccountSession], revoking: String? = nil, note: AccountNote? = nil)
    /// No list came back, in the core's words or the board's.
    case failed(AccountNote)
}

/// Where the Account window is.
public enum AccountPhase: Equatable, Sendable {
    /// Nobody is signed in: the address field, and why, when this Mac was signed out.
    case signedOut(email: String, note: AccountNote?)
    /// A code was asked for, and the board has not answered.
    case askingForCode(email: String)
    /// The board mailed a code: the code field.
    case codeSent(CodeSent)
    /// The code is on its way to the board.
    case verifying(CodeSent)
    /// Signed in: who, the person's sessions, and how the last thing went.
    case signedIn(SignedInPerson, sessions: AccountSessions, note: AccountNote?)
    /// Signing out: the core forgot the session, and the board is asked to end it.
    case signingOut(SignedInPerson)
}

/// What a button or a field of the window does.
public enum AccountAction: Equatable, Sendable {
    case setEmail(String)
    case setCode(String)
    case sendCode
    case verify
    /// Another code, for the same address.
    case sendNewCode
    /// Back to the address field.
    case changeEmail
    case readSessions
    case revoke(String)
    case signOut
    // CC-75: the person's projects.
    case readProjects
    /// The form of a new project.
    case newProject
    /// The form of a repository added to the project of this id.
    case newRepository(project: String)
    case setProjectName(String)
    case setRepository(String)
    /// The form's button: proposes its write, which CC's window confirms behind Touch ID.
    case proposeProject
    /// The form's Cancel: the list again, and nothing proposed.
    case closeForm
}

/// A text field of the window.
public struct AccountField: Equatable, Sendable {
    public enum Kind: Sendable, Hashable {
        case email, code
        // CC-75: a new project's name, and a repository's.
        case projectName, repository
    }

    public let kind: Kind
    public let label: String
    public let value: String
    public let prompt: String
    public let isEnabled: Bool
    public let voiceOver: String
    /// CC-75: under the field, what it makes or what is wrong with what was typed.
    public var hint: String? = nil
    /// CC-75: what was typed is wrong, and the hint says why.
    public var isWrong = false
}

/// A button of the window.
public struct AccountButton: Equatable, Sendable, Identifiable {
    public enum Role: Sendable, Equatable {
        case primary, outline, danger
    }

    public let text: String
    public let voiceOver: String
    public let action: AccountAction
    public let role: Role
    public let isEnabled: Bool

    public var id: String { text }

    public init(text: String, voiceOver: String? = nil, action: AccountAction, role: Role, isEnabled: Bool = true) {
        self.text = text
        self.voiceOver = voiceOver ?? text
        self.action = action
        self.role = role
        self.isEnabled = isEnabled
    }
}

/// A row of the sessions list.
public struct AccountSessionRow: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let lines: [String]
    public let chip: Chip?
    public let revoke: AccountButton?
    public let voiceOver: String
}

/// The sessions part of the window.
public struct AccountSessionsPart: Equatable, Sendable {
    public let title: String
    public let rows: [AccountSessionRow]
    /// Reading, or why there is no list, or how the last revoke went.
    public let status: WriteSheetStatus?
    public let readAgain: AccountButton?
}

/// What the Account window shows.
public struct AccountScreen: Equatable, Sendable {
    public let title: String
    public let lede: String
    /// Who is signed in, where, and in which organizations.
    public let facts: [PageFact]
    public let email: AccountField?
    public let code: AccountField?
    public let status: WriteSheetStatus?
    /// The button Return presses.
    public let primary: AccountButton?
    public let secondary: [AccountButton]
    public let sessions: AccountSessionsPart?
    public let isBusy: Bool
    /// What VoiceOver reads as the window changes: the status, when there is one.
    public let voiceOver: String
    /// CC-75: the person's projects, or the form of a new one, while they are signed in.
    public var projects: AccountProjectsPart? = nil
}

/// What the Account window draws and what its buttons do: the app's flow, or a catalog fixture.
@MainActor
public protocol AccountViewModel: AnyObject {
    var screen: AccountScreen { get }
    func perform(_ action: AccountAction)
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

public enum AccountPresenter {
    /// The window's name, in the menu and the Window menu.
    public static let title = "Account"
    /// CC's menu: the row that opens the window.
    public static let menuSignIn = "Sign in…"
    /// CC's menu, while somebody is signed in.
    public static func menuSignedIn(_ email: String) -> String { "Signed in as \(email)…" }

    /// The window in a phase, with the person's projects while they are signed in (CC-75).
    /// `paired`: the boards this Mac holds a key for, which the list marks.
    public static func screen(
        _ phase: AccountPhase, host: String, context: StudioContext, projects: AccountProjects?, paired: Set<BoardName>
    ) -> AccountScreen {
        var screen = screen(phase, host: host, context: context)
        if case .signedIn = phase, let projects {
            screen.projects = projectsPart(projects, paired: paired, host: host, context: context)
        }
        return screen
    }

    /// The window in a phase. `host`: the service's, such as dash.commitcycle.com.
    public static func screen(_ phase: AccountPhase, host: String, context: StudioContext) -> AccountScreen {
        switch phase {
        case .signedOut(let email, let note):
            return signedOut(email: email, note: note, busy: false, host: host)
        case .askingForCode(let email):
            return signedOut(email: email, note: AccountNote(tone: .busy, text: "Asking \(host) to mail a code to \(email)…"), busy: true, host: host)
        case .codeSent(let sent):
            return code(sent, busy: false, host: host, context: context)
        case .verifying(let sent):
            return code(sent, busy: true, host: host, context: context)
        case .signedIn(let person, let sessions, let note):
            return signedIn(person, sessions: sessions, note: note, busy: false, context: context)
        case .signingOut(let person):
            return signedIn(
                person, sessions: .listed([]), note: AccountNote(tone: .busy, text: "Signing out of \(person.host)…"), busy: true,
                context: context)
        }
    }

    // MARK: - Signing in

    static let lede =
        "You are not signed in on this Mac: CC shows none of your projects, and decides as the paired Mac. "
        + "Sign in as yourself to see your projects and make new ones, and to decide on your boards as yourself. "
        + "CC mails you a code: there is no password. Each decision still goes through Touch ID or your Mac's password."

    static func signedOut(email: String, note: AccountNote?, busy: Bool, host: String) -> AccountScreen {
        let status = note.map(status)
        let ready = looksLikeAddress(email) && !busy
        return AccountScreen(
            title: "Sign in to CC", lede: lede, facts: [],
            email: AccountField(
                kind: .email, label: "Email", value: email, prompt: "you@example.com", isEnabled: !busy,
                voiceOver: "Your email address. \(host) mails a sign-in code to it"),
            code: nil, status: status,
            primary: AccountButton(
                text: "Send code", voiceOver: "Send a sign-in code to \(email.isEmpty ? "your address" : email)", action: .sendCode,
                role: .primary, isEnabled: ready),
            secondary: [], sessions: nil, isBusy: busy, voiceOver: voiceOver(status))
    }

    static func code(_ sent: CodeSent, busy: Bool, host: String, context: StudioContext) -> AccountScreen {
        let expired = sent.isExpired(at: context.now)
        let at = StudioPresenter.clockTime(sent.sentAt, context: context)
        var note = sent.note
        if busy {
            note = AccountNote(tone: .busy, text: "Signing in at \(host)…")
        } else if expired {
            note = AccountNote(
                tone: .warning, text: "The code mailed at \(at) has expired: a code lasts 10 minutes.",
                detail: "Send a new one, and type it within 10 minutes.")
        }
        let status = note.map(status)
        let from = sent.from.map { ", from \($0)" } ?? ""
        let lede = "\(host) mailed a six-digit code to \(sent.email)\(from) at \(at). Type it here within 10 minutes of it."
        let digits = isCode(sent.code)
        let primary =
            expired
            ? AccountButton(text: "Send a new code", voiceOver: "Send a new code to \(sent.email)", action: .sendNewCode, role: .primary, isEnabled: !busy)
            : AccountButton(text: "Sign in", voiceOver: "Sign in with the code", action: .verify, role: .primary, isEnabled: digits && !busy)
        var secondary: [AccountButton] = []
        if !expired {
            secondary.append(
                AccountButton(text: "Send a new code", voiceOver: "Send a new code to \(sent.email)", action: .sendNewCode, role: .outline, isEnabled: !busy))
        }
        secondary.append(AccountButton(text: "Use another address", action: .changeEmail, role: .outline, isEnabled: !busy))
        return AccountScreen(
            title: "Check your mail", lede: lede, facts: [],
            email: nil,
            code: AccountField(
                kind: .code, label: "Code", value: sent.code, prompt: "123456", isEnabled: !busy && !expired,
                voiceOver: "The six-digit code mailed to \(sent.email)"),
            status: status, primary: primary, secondary: secondary, sessions: nil, isBusy: busy, voiceOver: voiceOver(status))
    }

    // MARK: - Signed in

    static func signedIn(
        _ person: SignedInPerson, sessions: AccountSessions, note: AccountNote?, busy: Bool, context: StudioContext
    ) -> AccountScreen {
        let status = note.map(status)
        var facts = [
            PageFact(label: "Signed in as", value: person.email),
            PageFact(label: "Service", value: person.host),
            PageFact(label: "Organizations", value: organizations(person)),
        ]
        let ends = person.signedInAt.addingTimeInterval(TimeInterval(SignedInPerson.sessionDays * 86_400))
        facts.append(
            PageFact(
                label: "Session",
                value: "Signed in on this Mac \(StudioPresenter.ago(person.signedInAt, context: context)), until \(day(ends, context: context)), in this Mac's Keychain"))
        let lede = signedInLede(person)
        let signOut = AccountButton(
            text: "Sign out", voiceOver: "Sign out of \(person.host) on this Mac", action: .signOut, role: .danger, isEnabled: !busy)
        return AccountScreen(
            title: "Signed in to CC", lede: lede, facts: facts, email: nil, code: nil, status: status, primary: nil,
            secondary: [signOut], sessions: busy ? nil : sessionsPart(sessions, context: context), isBusy: busy,
            voiceOver: voiceOver(status))
    }

    /// What CC does as the person with this Mac's session (CC-75): every write whose credential
    /// is their session, each behind Touch ID or the Mac's password; what this window does with it
    /// when they press it; and what it reads with it. CC-74: amending a started task's ask, and a
    /// cancel the board takes only from a person.
    static func signedInLede(_ person: SignedInPerson) -> String {
        "With this Mac's session, CC does as \(person.email) only what you confirm behind Touch ID or your Mac's password: "
            + "deciding access requests, checking criteria and closing as a reviewer, amending a started task's ask, "
            + "a cancel the board takes only from a person, a plan's steps for a person, "
            + "an owner's settings, zone map, members and machines, confirming pairing codes, making invite tickets and connectors, "
            + "and making projects and repositories. In this window, it revokes the sessions you choose, and signs out when you ask. "
            + "With it, CC reads who you are, your projects, your organizations' members, machines and plan, and your sessions, "
            + "and shows what a change to a plan would do before you confirm it. Nothing else is done as you."
    }

    /// 'pow (owner) · acme (member)', or that the person belongs to none.
    static func organizations(_ person: SignedInPerson) -> String {
        guard !person.memberships.isEmpty else { return "None: the board lets you decide on no board yet" }
        return person.memberships.map { "\($0.organization) (\($0.isOwner ? "owner" : "member"))" }.joined(separator: " · ")
    }

    static func sessionsPart(_ sessions: AccountSessions, context: StudioContext) -> AccountSessionsPart {
        let title = "Your sessions"
        let readAgain = AccountButton(text: "Read again", voiceOver: "Read your sessions again", action: .readSessions, role: .outline)
        switch sessions {
        case .reading:
            return AccountSessionsPart(
                title: title, rows: [], status: WriteSheetStatus(tone: .busy, text: "Reading your sessions…", detail: nil), readAgain: nil)
        case .failed(let note):
            return AccountSessionsPart(title: title, rows: [], status: status(note), readAgain: readAgain)
        case .listed(let list, let revoking, let note):
            let ordered = list.filter(\.current) + list.filter { !$0.current }
            let rows = ordered.map { row($0, revoking: revoking, context: context) }
            var status = note.map(Self.status)
            if let revoking, let session = list.first(where: { $0.id == revoking }) {
                status = WriteSheetStatus(tone: .busy, text: "Revoking \(name(session))…", detail: nil)
            }
            if list.isEmpty, status == nil {
                status = WriteSheetStatus(tone: .neutral, text: "The board lists no session of yours.", detail: nil)
            }
            return AccountSessionsPart(title: title, rows: rows, status: status, readAgain: revoking == nil ? readAgain : nil)
        }
    }

    static func row(_ session: AccountSession, revoking: String?, context: StudioContext) -> AccountSessionRow {
        let title = session.current ? "This Mac" : name(session)
        var lines: [String] = []
        if let created = session.createdAt { lines.append("Signed in \(StudioPresenter.ago(created, context: context))") }
        if let seen = session.lastSeenAt {
            lines.append("Last used \(StudioPresenter.ago(seen, context: context))")
        } else {
            lines.append("Not used since it signed in")
        }
        if let ends = session.expiresAt { lines.append("Ends \(day(ends, context: context))") }
        if session.current { lines.append("Sign out to end it.") }
        let revoke =
            session.current
            ? nil
            : AccountButton(
                text: "Revoke", voiceOver: "Revoke the session \(title). It is signed out at once", action: .revoke(session.id),
                role: .outline, isEnabled: revoking == nil)
        return AccountSessionRow(
            id: session.id, title: title, lines: lines, chip: session.current ? Chip(text: "Current", tone: .primary) : nil,
            revoke: revoke, voiceOver: ([title] + lines).joined(separator: ". "))
    }

    /// What a session is called: its label, as the board keeps it.
    static func name(_ session: AccountSession) -> String {
        guard let label = session.label, !label.isEmpty else { return "A session with no name" }
        switch label {
        case "mac": return "A Mac"
        case "console": return "The console"
        case "cli": return "The command line"
        default: return label
        }
    }

    // MARK: - The words of a phase change

    /// What the window says when the board no longer takes this Mac's session: it was revoked,
    /// or it expired. `said`: the core's words.
    public static func sessionEnded(host: String, said: String?) -> AccountNote {
        // The core's own sentence says what the line above says: what is left is the board's words.
        let lead = "\(host) no longer takes this Mac's session: it was revoked, or it expired."
        var detail = said?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text = detail, text.hasPrefix(lead) {
            detail = String(text.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
        }
        return AccountNote(
            tone: .warning, text: "\(lead) Sign in again to decide as yourself.", detail: detail?.isEmpty == false ? detail : nil)
    }

    static func status(_ note: AccountNote) -> WriteSheetStatus {
        WriteSheetStatus(tone: note.tone, text: note.text, detail: note.detail)
    }

    static func voiceOver(_ status: WriteSheetStatus?) -> String {
        status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? ""
    }

    /// A day in the context's locale and time zone: 'Jan 24, 2027'.
    static func day(_ date: Date, context: StudioContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Whether the text could be an address mail reaches: something, an at sign, a domain with a
    /// dot, within the 254 UTF-16 code units the core takes of one (CC-87).
    public static func looksLikeAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, trimmed.utf16.count <= 254, !trimmed.contains(where: \.isWhitespace) else {
            return false
        }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domain.count >= 2 && domain.allSatisfy { !$0.isEmpty }
    }

    /// Whether the text is a code as the board mails it: six digits.
    public static func isCode(_ text: String) -> Bool {
        text.count == 6 && text.allSatisfy { ("0"..."9").contains($0) }
    }
}
