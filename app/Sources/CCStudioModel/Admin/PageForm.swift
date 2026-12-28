import CCBoardView
import Foundation

// The forms of an owner's administration (CC-41): what a person types or chooses for a
// change, and the change it makes. The form proposes; the confirmation sheet sends, behind
// Touch ID, once. Every rule here is the core's own (core/src/protocol/messages.ts), so that
// a form never proposes what the core would refuse to send.

/// A form on a page: its fields, and the button that proposes the change they make.
public struct PageForm: Equatable, Sendable, Identifiable {
    /// What the values make.
    public enum Target: Equatable, Sendable {
        /// A member added, with a role.
        case addMember
        /// A pairing code confirmed for the board.
        case approveCode
        /// Where a verifier looks, added under its label.
        case addProofURL
        /// The PR policy's GitHub repository.
        case githubRepo
        /// The PR policy's credential binding, by name.
        case prCredential
        /// The proof settings' note.
        case proofNotes
        /// The checks a CI close requires.
        case proofChecks
        /// One zone of the board's copy of the zone map.
        case zone
    }

    /// Unique within the page.
    public let id: String
    public let board: BoardName
    /// Who the change it proposes is made by: the person signed in (CC-37), whose session the
    /// core sends it with.
    public let decider: ProposedWrite.Decider
    public let target: Target
    public let fields: [PageFormField]
    /// The button: 'Add', 'Confirm', 'Change'.
    public let submit: String
    /// What VoiceOver reads for the button.
    public let voiceOver: String

    public init(
        id: String, board: BoardName, decider: ProposedWrite.Decider, target: Target, fields: [PageFormField], submit: String,
        voiceOver: String
    ) {
        self.id = id
        self.board = board
        self.decider = decider
        self.target = target
        self.fields = fields
        self.submit = submit
        self.voiceOver = voiceOver
    }

    /// What each field holds before anything is typed.
    public var initialValues: [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0.initial) })
    }

    /// The change the values make, or why they make none. A field missing from `values`
    /// holds what it held at first.
    public func proposal(_ values: [String: String]) -> PageFormProposal {
        func value(_ id: String) -> String {
            (values[id] ?? fields.first { $0.id == id }?.initial ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func write(_ change: AdminChange) -> PageFormProposal {
            .write(ProposedWrite(board: board, admin: change, decider: decider))
        }
        switch target {
        case .addMember:
            let email = value("email")
            guard !email.isEmpty else { return .incomplete }
            guard PageFormRules.isEmail(email) else { return .invalid("Type an email address, as name@example.com.") }
            let role = AdminRead.Member.Role(rawValue: value("role")) ?? .member
            return write(.addMember(email: email, role: role))
        case .approveCode:
            let typed = value("code")
            guard !typed.isEmpty else { return .incomplete }
            guard let code = PageFormRules.pairingCode(typed) else {
                return .invalid("A code is 8 letters and digits, as the machine shows it: XXXX-XXXX.")
            }
            return write(.approveCode(code, base: nil))
        case .addProofURL:
            let label = value("label")
            let url = value("url")
            guard !label.isEmpty, !url.isEmpty else { return .incomplete }
            guard label.utf16.count <= 40 else { return .invalid("A label is at most 40 characters.") }
            guard PageFormRules.isHTTPS(url) else { return .invalid("The address starts with https, and has no spaces.") }
            return write(.addProofURL(label: label, url: url))
        case .githubRepo:
            let repo = value("repo")
            guard !repo.isEmpty else { return .incomplete }
            guard PageFormRules.isGitHubRepo(repo) else { return .invalid("Type the repository as owner/name.") }
            return write(.githubRepo(repo))
        case .prCredential:
            let name = value("credential")
            guard !name.isEmpty else { return .incomplete }
            guard PageFormRules.isCredentialName(name) else {
                return .invalid("A binding's name starts with CC_, in capitals, digits and underscores: never the secret itself.")
            }
            return write(.prCredential(name))
        case .proofNotes:
            let notes = value("notes")
            guard notes != (fields.first { $0.id == "notes" }?.initial ?? "").trimmingCharacters(in: .whitespacesAndNewlines) else {
                return .incomplete
            }
            guard notes.utf16.count <= 1000 else { return .invalid("The note is at most 1,000 characters.") }
            return write(.proofNotes(notes))
        case .proofChecks:
            let typed = value("checks")
            guard typed != (fields.first { $0.id == "checks" }?.initial ?? "") else { return .incomplete }
            let checks = typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard checks.count <= 10 else { return .invalid("At most 10 checks.") }
            guard checks.allSatisfy({ $0.utf16.count <= 100 }) else { return .invalid("A check's name is at most 100 characters.") }
            return write(.proofChecks(checks))
        case .zone:
            let zone = value("zone")
            guard !zone.isEmpty else { return .incomplete }
            var edit = AdminChange.ZoneEdit(zone: zone)
            edit.risk = BoardView.Risk(rawValue: value("risk"))
            edit.policy = BoardView.Policy(rawValue: value("policy"))
            let owner = value("owner")
            if !owner.isEmpty {
                guard PageFormRules.isEmail(owner) else { return .invalid("The owner is an email address, as name@example.com.") }
                edit.owner = owner
            }
            let add = value("add")
            if !add.isEmpty {
                guard add.utf16.count <= 120, !add.contains(where: \.isWhitespace) else {
                    return .invalid("A path is at most 120 characters, with no spaces.")
                }
                edit.addPaths = [add]
            }
            let remove = value("remove")
            if !remove.isEmpty { edit.removePaths = [remove] }
            guard !edit.isEmpty else { return .incomplete }
            return write(.zone(edit))
        }
    }
}

/// A field of a form.
public struct PageFormField: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// Text, with what it shows while empty.
        case text(placeholder: String)
        /// One of these.
        case choice([PageFormChoice])
    }

    public let id: String
    public let label: String
    public let kind: Kind
    /// What it holds before anything is typed or chosen.
    public let initial: String
    /// One line under it, when it needs one.
    public let hint: String?

    public init(id: String, label: String, kind: Kind, initial: String = "", hint: String? = nil) {
        self.id = id
        self.label = label
        self.kind = kind
        self.initial = initial
        self.hint = hint
    }
}

/// A choice of a field: what it sends, and what it says.
public struct PageFormChoice: Equatable, Sendable, Identifiable {
    /// What the field holds once it is chosen.
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// What a form's values make.
public enum PageFormProposal: Equatable, Sendable {
    /// Not enough typed yet: the button waits.
    case incomplete
    /// What is wrong with what was typed, and how to put it right.
    case invalid(String)
    /// The change, which the button proposes to the confirmation sheet.
    case write(ProposedWrite)

    /// The change, when there is one.
    public var write: ProposedWrite? {
        if case .write(let write) = self { return write }
        return nil
    }

    /// What is wrong, when something is.
    public var problem: String? {
        if case .invalid(let problem) = self { return problem }
        return nil
    }
}

/// The core's rules for what a person types (core/src/protocol/messages.ts). Each length is counted
/// as the core counts it, in UTF-16 code units (CC-87).
enum PageFormRules {
    static func isEmail(_ text: String) -> Bool {
        guard text.utf16.count <= 254, !text.contains(where: \.isWhitespace) else { return false }
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domain.count >= 2 && !domain[0].isEmpty && !domain.last!.isEmpty
    }

    /// A pairing code as the core takes it, `XXXX-XXXX` in capitals and the digits 2 to 9,
    /// from what a person typed: any case, with or without the dash and spaces.
    static func pairingCode(_ text: String) -> String? {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ23456789")
        let letters = text.uppercased().filter { $0 != "-" && !$0.isWhitespace }
        guard letters.count == 8, letters.allSatisfy(allowed.contains) else { return nil }
        return "\(letters.prefix(4))-\(letters.suffix(4))"
    }

    static func isHTTPS(_ text: String) -> Bool {
        text.utf16.count <= 300 && text.lowercased().hasPrefix("https://") && text.utf16.count > 8 && !text.contains(where: \.isWhitespace)
    }

    static func isGitHubRepo(_ text: String) -> Bool {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return text.utf16.count <= 100 && parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(allowed.contains) }
    }

    static func isCredentialName(_ text: String) -> Bool {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        return text.hasPrefix("CC_") && text.utf16.count > 3 && text.utf16.count <= 67 && text.allSatisfy(allowed.contains)
    }
}
