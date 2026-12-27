import CCCoreLink
import CCStudioModel
import Foundation

// The Account window's work (CC-37): ask the board's service for a code, trade it for a
// session labelled mac, keep the session in the Keychain and hand it to the core, list and
// revoke the person's sessions, and sign out. Every request goes through the core, to the
// service's /v1/auth/ routes: the app talks to no network itself. Since CC-75, while the window
// shows, who the person is as the board holds them now (GET /v1/me, through the core), and the
// form of a new project or repository, whose write the Studio's sheet confirms behind Touch ID.

/// What signing in needs of the core: its six sign-in methods, and session.set again once a
/// session is kept or forgotten. The app's ``CCCoreLink/CoreSupervisor`` is one; the tests
/// have a fake, and the real core.
public protocol AccountCore: Sendable {
    func authCode(base: String, email: String, timeout: Duration) async throws -> AuthCode.Result
    func authVerify(base: String, email: String, code: String, timeout: Duration) async throws -> AuthVerify.Result
    func sessionList(base: String, timeout: Duration) async throws -> SessionList.Result
    func sessionRevoke(base: String, session: String, timeout: Duration) async throws -> SessionRevoke.Result
    func authLogout(base: String, timeout: Duration) async throws -> AuthLogout.Result
    /// Hands the core every session the app keeps again, from the session store.
    func sessionsChanged(timeout: Duration) async throws -> [String]
    /// CC-75: who the person signed in at `base` is, as the board holds them now.
    func accountRead(base: String, timeout: Duration) async throws -> AccountRead.Answer
}

extension CoreSupervisor: AccountCore {}

/// The Account window's model: one person at the app's service, signed in or not.
@MainActor
public final class AccountFlow: AccountViewModel {
    public private(set) var phase: AccountPhase {
        didSet {
            guard phase != oldValue else { return }
            changed()
        }
    }
    public var onChange: (@MainActor () -> Void)?
    /// Called after every change, as ``onChange`` is: the menu's, which names who is signed in.
    private var observers: [@MainActor () -> Void] = []

    // CC-75: the person's projects.

    /// The person's projects as the board last answered them, and the form of a new one.
    public private(set) var projects = AccountProjects() {
        didSet {
            guard projects != oldValue else { return }
            changed()
        }
    }
    /// The boards this Mac holds a key for, as the Studio last said: the list marks them.
    private var paired: Set<BoardName> = [] {
        didSet {
            guard paired != oldValue else { return }
            changed()
        }
    }
    /// Proposes a write to the Studio's desk, which its sheet confirms behind Touch ID: true
    /// when the desk took it, and then `closed` is called once the sheet closes. The app's.
    public var propose: (@MainActor (ProposedWrite, @escaping @MainActor (WriteOutcome?) -> Void) -> Bool)?
    /// How often the projects are asked for while the window shows: the core reads the board
    /// at most once in 30 seconds, and answers its last read between.
    private let pollEvery: Duration
    /// Whether the window shows: the projects are asked for only then.
    private var visible = false
    private var poll: Task<Void, Never>?
    /// A read of the projects is on its way.
    private var readingProjects = false
    /// Who the person is now, when the Keychain did not keep it: kept again at the next read.
    private var unkept: SignedInPerson?

    /// The service's address: https://dash.commitcycle.com in the app.
    public let base: String
    private let core: any AccountCore
    private let store: any SessionStore
    private weak var studio: StudioModel?
    private let clock: @MainActor () -> Date
    private let locale: Locale
    private let timeZone: TimeZone
    /// What the window is doing, so that a second press does nothing more.
    private var working = false
    /// The service's links: the presenters read the time by a context that holds them.
    private let links: StudioLinks

    public init(
        core: any AccountCore, store: any SessionStore, base: String, studio: StudioModel?,
        clock: @escaping @MainActor () -> Date = { Date() }, locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent, pollEvery: Duration = .seconds(10)
    ) {
        self.pollEvery = pollEvery
        self.core = core
        self.store = store
        self.base = base
        self.studio = studio
        self.clock = clock
        self.locale = locale
        self.timeZone = timeZone
        // The app's base is always an address; a default keeps the type whole.
        links = StudioLinks(base: base) ?? StudioLinks(base: "https://dash.commitcycle.com")!
        let person = (try? store.people())?.first { $0.base == base }
        phase = person.map { .signedIn($0, sessions: .reading, note: nil) } ?? .signedOut(email: "", note: nil)
        studio?.signedIn(person)
        studio?.onSessionEnded = { [weak self] message in self?.sessionEnded(said: message) }
    }

    /// The service's host, as the window names it.
    public var host: String {
        URL(string: base)?.host ?? base
    }

    /// The person signed in, while one is.
    public var person: SignedInPerson? {
        switch phase {
        case .signedIn(let person, _, _), .signingOut(let person): person
        default: nil
        }
    }

    public var screen: AccountScreen {
        AccountPresenter.screen(
            phase, host: host, context: StudioContext(now: clock(), locale: locale, timeZone: timeZone, links: links), projects: projects,
            paired: paired)
    }

    /// Calls `observer` after every change, from now on.
    public func observe(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    /// The window opened: signed in, the sessions are read again, and the projects are asked
    /// for while it shows (CC-75).
    public func shown() {
        if case .signedIn = phase { readSessions() }
        visible = true
        startPolling()
    }

    /// The window closed (CC-75): the projects are asked for no more until it shows again.
    public func hidden() {
        visible = false
        poll?.cancel()
        poll = nil
    }

    public func perform(_ action: AccountAction) {
        switch action {
        case .setEmail(let email):
            if case .signedOut(_, let note) = phase { phase = .signedOut(email: email, note: note) }
        case .setCode(let code):
            // Digits only, six at most: what a pasted code with spaces leaves.
            let digits = String(code.filter { ("0"..."9").contains($0) }.prefix(6))
            if case .codeSent(var sent) = phase {
                sent.code = digits
                phase = .codeSent(sent)
            }
        case .sendCode:
            if case .signedOut(let email, _) = phase { sendCode(to: email) }
        case .sendNewCode:
            if case .codeSent(let sent) = phase { sendCode(to: sent.email) }
        case .changeEmail:
            if case .codeSent(let sent) = phase { phase = .signedOut(email: sent.email, note: nil) }
        case .verify:
            verify()
        case .readSessions:
            readSessions()
        case .revoke(let id):
            revoke(id)
        case .signOut:
            signOut()
        // CC-75
        case .readProjects:
            readProjects(manual: true)
        case .newProject:
            openForm(AccountForm(kind: .newProject))
        case .newRepository(let id):
            if let project = projects.projects?.first(where: { $0.id == id }) {
                openForm(AccountForm(kind: .newRepository(project: id, name: project.name)))
            }
        case .setProjectName(let text):
            if var form = projects.form, !form.isProposed, form.name != text {
                form.name = text
                form.note = nil
                projects.form = form
            }
        case .setRepository(let text):
            if var form = projects.form, !form.isProposed, form.repo != text {
                form.repo = text
                form.note = nil
                projects.form = form
            }
        case .proposeProject:
            proposeProject()
        case .closeForm:
            if projects.form?.isProposed == false { projects.form = nil }
        }
    }

    // MARK: - The person's projects (CC-75)

    /// Asks for the projects now, then again every ``pollEvery`` while the window shows.
    private func startPolling() {
        guard poll == nil else { return }
        let every = pollEvery
        poll = Task { [weak self] in
            while !Task.isCancelled, self?.pollOnce() == true {
                try? await Task.sleep(for: every)
            }
        }
    }

    /// One round of the poll: false once the window no longer shows.
    private func pollOnce() -> Bool {
        guard visible else { return false }
        readProjects(manual: false)
        return true
    }

    /// Asks the core who the person is. The poll's asking says nothing on the window: only the
    /// first read, and Read again, show that one is on its way.
    private func readProjects(manual: Bool) {
        paired = Set(studio?.state.paired ?? [])
        guard !readingProjects, case .signedIn(let person, _, _) = phase else { return }
        readingProjects = true
        if manual || projects.projects == nil { projects.isReading = true }
        let core = core
        let base = base
        Task { [weak self] in
            let answer: Result<AccountRead.Answer, any Error>
            do {
                answer = .success(try await core.accountRead(base: base, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            await self?.projectsRead(person, answer)
        }
    }

    private func projectsRead(_ person: SignedInPerson, _ answer: Result<AccountRead.Answer, any Error>) async {
        readingProjects = false
        // Read for a person who signed out since: nothing of it is kept.
        guard case .signedIn(let now, _, _) = phase, now.base == person.base, now.email == person.email else { return }
        var next = projects
        next.isReading = false
        switch answer {
        case .success(let result) where result.status == .read:
            let list = result.projects?.rows ?? []
            next.projects = list
            next.leftOut = result.projects?.leftOut ?? 0
            next.readAt = result.readAt.flatMap(PairingPresenter.date)
            next.note = nil
            projects = next
            refresh(now, list, leftOut: next.leftOut)
        case .success(let result) where result.status == .signedOut:
            projects = next
            await forget(now, said: result.message)
        case .success(let result):
            let words = result.status == .refused ? "\(host) did not list your projects, in its words:" : "Your projects could not be read."
            next.note = AccountNote(tone: .warning, text: words, detail: result.message)
            projects = next
        case .failure(let error):
            next.note = AccountNote(tone: .warning, text: "Your projects could not be read.", detail: CoreTrouble.describe(error))
            projects = next
        }
    }

    /// Who the person is now: their projects and roles as the board read them, which the
    /// Studio decides by and the Keychain keeps with their session. Not while the sessions are
    /// read or one is revoked, whose answers are for the person as they were: the next read does it.
    private func refresh(_ person: SignedInPerson, _ list: [AccountRead.Project], leftOut: Int) {
        guard !working, case .signedIn(_, let sessions, let note) = phase else { return }
        let updated = person.reading(list, leftOut: leftOut)
        if let updated {
            studio?.signedIn(updated)
            phase = .signedIn(updated, sessions: sessions, note: note)
        }
        guard let keep = updated ?? unkept else { return }
        do {
            try store.update(keep)
            unkept = nil
        } catch {
            unkept = keep
            projects.note = AccountNote(
                tone: .warning, text: "CC could not keep your projects in the Keychain: it reads them again each time this window opens.",
                detail: "\(error)")
        }
    }

    private func openForm(_ form: AccountForm) {
        guard case .signedIn = phase, projects.form?.isProposed != true else { return }
        projects.form = form
    }

    /// The form's button: proposes its write to the Studio's desk, whose sheet confirms it behind
    /// Touch ID, once. The form waits until the sheet closes.
    private func proposeProject() {
        guard case .signedIn(let person, _, _) = phase, var form = projects.form, !form.isProposed,
            let write = form.write(base: base, as: person, projects: projects.projects ?? [])
        else { return }
        form.isProposed = true
        form.note = nil
        projects.form = form
        let taken = propose?(write) { [weak self] outcome in self?.proposalClosed(outcome) } ?? false
        if !taken, var waiting = projects.form, waiting.isProposed {
            waiting.isProposed = false
            waiting.note = AccountNote(tone: .warning, text: "Another decision is open in CC's window: finish it, then try again.")
            projects.form = waiting
        }
    }

    /// The sheet of the form's write closed: done, the list again, read at once; cancelled,
    /// the form as it was typed; refused or failed, the form, with the board's words.
    private func proposalClosed(_ outcome: WriteOutcome?) {
        guard var form = projects.form, form.isProposed else { return }
        form.isProposed = false
        switch outcome {
        case nil:
            projects.form = form
        case .refused(_, let message, _)?:
            form.note = AccountNote(tone: .danger, text: "\(host) refused it, in its words:", detail: message)
            projects.form = form
        case .failed(let message, let sent)?:
            form.note =
                sent
                ? AccountNote(tone: .warning, text: "No answer came back that CC can read: your projects say whether the board did it.", detail: message)
                : AccountNote(tone: .danger, text: "Nothing was sent.", detail: message)
            projects.form = form
            if sent { readProjects(manual: false) }
        case .done?, .changed?, .made?, .ran?:
            projects.form = nil
            readProjects(manual: false)
        }
    }

    // MARK: - Signing in

    private func sendCode(to typed: String) {
        let email = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working, AccountPresenter.looksLikeAddress(email) else { return }
        working = true
        phase = .askingForCode(email: email)
        let core = core
        let base = base
        Task { [weak self] in
            let answer: Result<AuthCode.Result, any Error>
            do {
                answer = .success(try await core.authCode(base: base, email: email, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            self?.codeAsked(email: email, answer)
        }
    }

    private func codeAsked(email: String, _ answer: Result<AuthCode.Result, any Error>) {
        working = false
        switch answer {
        case .success(let result) where result.status == .sent:
            phase = .codeSent(CodeSent(email: email, sentAt: clock(), from: result.from))
        case .success(let result) where result.status == .refused:
            phase = .signedOut(
                email: email, note: AccountNote(tone: .danger, text: "\(host) did not send a code, in its words:", detail: result.message))
        case .success(let result):
            phase = .signedOut(email: email, note: AccountNote(tone: .warning, text: "No code was sent.", detail: result.message))
        case .failure(let error):
            phase = .signedOut(
                email: email, note: AccountNote(tone: .warning, text: "No code was sent.", detail: CoreTrouble.describe(error)))
        }
    }

    private func verify() {
        guard !working, case .codeSent(var sent) = phase, AccountPresenter.isCode(sent.code) else { return }
        // Past its 10 minutes, the board takes it from nobody: nothing is sent.
        guard !sent.isExpired(at: clock()) else { return }
        working = true
        sent.note = nil
        phase = .verifying(sent)
        let core = core
        let base = base
        let typed = sent
        Task { [weak self] in
            let answer: Result<AuthVerify.Result, any Error>
            do {
                answer = .success(try await core.authVerify(base: base, email: typed.email, code: typed.code, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            await self?.verified(typed, answer)
        }
    }

    private func verified(_ typed: CodeSent, _ answer: Result<AuthVerify.Result, any Error>) async {
        var sent = typed
        sent.code = ""
        switch answer {
        case .success(let result) where result.status == .signedIn:
            guard let token = result.token, let email = result.email else {
                working = false
                sent.note = AccountNote(tone: .warning, text: "\(host) answered in a way CC cannot read: you are not signed in.")
                phase = .codeSent(sent)
                return
            }
            let person = SignedInPerson(
                base: base, email: email,
                memberships: (result.organizations ?? []).map { .init(organization: $0.id, isOwner: $0.role == .owner) },
                signedInAt: clock())
            await keep(person, session: token, sent: sent)
        case .success(let result) where result.status == .refused:
            working = false
            if result.http == 401, sent.isExpired(at: clock()) {
                // The board's words are the same for every code it does not take: the time says which.
                phase = .codeSent(sent)
            } else if result.http == 401 {
                sent.note = AccountNote(
                    tone: .danger, text: "\(host) did not take that code, in its words:", detail: result.message)
                phase = .codeSent(sent)
            } else {
                sent.note = AccountNote(tone: .danger, text: "\(host) refused it, in its words:", detail: result.message)
                phase = .codeSent(sent)
            }
        case .success(let result):
            working = false
            sent.note = AccountNote(tone: .warning, text: "You are not signed in.", detail: result.message)
            phase = .codeSent(sent)
        case .failure(let error):
            working = false
            sent.note = AccountNote(tone: .warning, text: "You are not signed in.", detail: CoreTrouble.describe(error))
            phase = .codeSent(sent)
        }
    }

    /// Keeps the session in the Keychain, and hands it to the core.
    private func keep(_ person: SignedInPerson, session: String, sent: CodeSent) async {
        do {
            try store.save(person, session: session)
        } catch {
            working = false
            var sent = sent
            sent.note = AccountNote(
                tone: .danger,
                text: "CC could not keep your session in the Keychain, so you are not signed in on this Mac.",
                detail:
                    "\(error) The board made a session for this Mac all the same, labelled mac: once you are signed in, revoke it under Your sessions here, or from another of your sessions.")
            phase = .codeSent(sent)
            return
        }
        studio?.signedIn(person)
        projects = AccountProjects()
        unkept = nil
        phase = .signedIn(person, sessions: .reading, note: nil)
        do {
            _ = try await core.sessionsChanged(timeout: .seconds(10))
        } catch {
            // The core holds it from its next start: say so, and the sessions are read once it does.
            working = false
            phase = .signedIn(
                person, sessions: .failed(AccountNote(tone: .warning, text: "CC's core does not hold your session yet.", detail: CoreTrouble.describe(error))),
                note: nil)
            return
        }
        working = false
        readSessions()
        // CC-75: the core holds the session now: who the person is, while the window shows.
        if visible { readProjects(manual: false) }
    }

    // MARK: - Signed in

    private func readSessions() {
        guard !working, case .signedIn(let person, let sessions, let note) = phase else { return }
        working = true
        if case .listed(let rows, _, _) = sessions {
            phase = .signedIn(person, sessions: .listed(rows), note: note)
        } else {
            phase = .signedIn(person, sessions: .reading, note: note)
        }
        let core = core
        let base = base
        Task { [weak self] in
            let answer: Result<SessionList.Result, any Error>
            do {
                answer = .success(try await core.sessionList(base: base, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            await self?.listed(person, answer)
        }
    }

    private func listed(_ person: SignedInPerson, _ answer: Result<SessionList.Result, any Error>) async {
        working = false
        guard case .signedIn(let now, _, let note) = phase, now == person else { return }
        switch answer {
        case .success(let result) where result.status == .listed:
            phase = .signedIn(person, sessions: .listed((result.sessions ?? []).map(Self.session)), note: note)
        case .success(let result) where result.status == .signedOut:
            await forget(person, said: result.message)
        case .success(let result):
            let words = result.status == .refused ? "\(host) did not list your sessions, in its words:" : "Your sessions could not be read."
            phase = .signedIn(person, sessions: .failed(AccountNote(tone: .warning, text: words, detail: result.message)), note: note)
        case .failure(let error):
            phase = .signedIn(
                person, sessions: .failed(AccountNote(tone: .warning, text: "Your sessions could not be read.", detail: CoreTrouble.describe(error))),
                note: note)
        }
    }

    private func revoke(_ id: String) {
        guard !working, case .signedIn(let person, .listed(let rows, .none, _), let note) = phase,
            let session = rows.first(where: { $0.id == id }), !session.current
        else { return }
        working = true
        phase = .signedIn(person, sessions: .listed(rows, revoking: id), note: note)
        let core = core
        let base = base
        Task { [weak self] in
            let answer: Result<SessionRevoke.Result, any Error>
            do {
                answer = .success(try await core.sessionRevoke(base: base, session: id, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            await self?.revoked(person, rows: rows, answer)
        }
    }

    private func revoked(_ person: SignedInPerson, rows: [AccountSession], _ answer: Result<SessionRevoke.Result, any Error>) async {
        working = false
        guard case .signedIn(let now, _, let note) = phase, now == person else { return }
        switch answer {
        case .success(let result) where result.status == .revoked:
            phase = .signedIn(person, sessions: .listed(rows), note: note)
            readSessions()
        case .success(let result) where result.status == .signedOut:
            await forget(person, said: result.message)
        case .success(let result):
            let words = result.status == .refused ? "\(host) did not revoke it, in its words:" : "The session may not be revoked."
            phase = .signedIn(person, sessions: .listed(rows, note: AccountNote(tone: .danger, text: words, detail: result.message)), note: note)
        case .failure(let error):
            phase = .signedIn(
                person,
                sessions: .listed(rows, note: AccountNote(tone: .warning, text: "The session may not be revoked.", detail: CoreTrouble.describe(error))),
                note: note)
        }
    }

    private func signOut() {
        guard !working, case .signedIn(let person, _, _) = phase else { return }
        working = true
        phase = .signingOut(person)
        let core = core
        let base = base
        Task { [weak self] in
            let answer: Result<AuthLogout.Result, any Error>
            do {
                answer = .success(try await core.authLogout(base: base, timeout: .seconds(15)))
            } catch {
                answer = .failure(error)
            }
            await self?.signedOut(person, answer)
        }
    }

    private func signedOut(_ person: SignedInPerson, _ answer: Result<AuthLogout.Result, any Error>) async {
        let note: AccountNote
        switch answer {
        case .success(let result) where result.status == .signedOut:
            note = AccountNote(tone: .success, text: "Signed out of \(host). This Mac decides as the paired Mac again.")
        case .success(let result):
            note = AccountNote(tone: .warning, text: "Signed out on this Mac. \(host) may not have ended the session.", detail: result.message)
        case .failure(let error):
            note = AccountNote(
                tone: .warning, text: "Signed out on this Mac. \(host) may not have ended the session.",
                detail: "\(CoreTrouble.describe(error)) Revoke it from another of your sessions, or it ends in 30 days.")
        }
        working = false
        await drop(person, email: person.email, note: note)
    }

    /// The board no longer takes this Mac's session: a decision, a list or a revoke said so.
    private func sessionEnded(said: String?) {
        guard let person else { return }
        Task { [weak self] in await self?.forget(person, said: said) }
    }

    private func forget(_ person: SignedInPerson, said: String?) async {
        await drop(person, email: person.email, note: AccountPresenter.sessionEnded(host: host, said: said))
    }

    /// Forgets the person: the Keychain item goes, and the core is handed what is left.
    private func drop(_ person: SignedInPerson, email: String, note: AccountNote) async {
        var note = note
        do {
            try store.delete(base: person.base)
        } catch {
            note = AccountNote(
                tone: .danger, text: note.text, detail: "CC could not delete the session from the Keychain: \(error)")
        }
        studio?.signedIn(nil)
        projects = AccountProjects()
        unkept = nil
        phase = .signedOut(email: email, note: note)
        _ = try? await core.sessionsChanged(timeout: .seconds(10))
    }

    private func changed() {
        onChange?()
        for observer in observers { observer() }
    }

    /// A session as the window holds it.
    static func session(_ row: PersonSession) -> AccountSession {
        AccountSession(
            id: row.id, label: row.label, createdAt: PairingPresenter.date(row.createdAt),
            expiresAt: PairingPresenter.date(row.expiresAt), lastSeenAt: row.lastSeenAt.flatMap(PairingPresenter.date),
            current: row.current)
    }
}

/// The sessions the store keeps, as the core takes them in session.set: what the app's
/// supervisor hands over at each start.
public enum SessionHandOver {
    public static func credentials(from store: any SessionStore) throws -> [SessionCredential] {
        try store.people().map { SessionCredential(base: $0.base, token: try store.session(base: $0.base)) }
    }
}
