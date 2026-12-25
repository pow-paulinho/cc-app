import Foundation

/// A pull request or a commit on github.com, of the repository a board names (CC-36): the one
/// kind of place beside the console's that leaves the app, for the browser. The owner chose
/// to let the app open these and nothing else of GitHub (2026-12-25). A link is made only
/// from parts that are checked: the repository, `owner/name`, as GitHub could have it; a
/// pull request's number; a commit's sha of 7 to 40 hex digits. Its address is made from them
/// alone, `https://github.com/<owner>/<name>/pull/<number>` or `…/commit/<sha>`, through
/// ``url``: nothing the board wrote is opened as it wrote it.
public struct GitHubLink: Hashable, Sendable {
    /// What on the repository the link opens.
    public enum Target: Hashable, Sendable {
        /// A pull request, by its number.
        case pullRequest(Int)
        /// A commit, by its sha, in lower case.
        case commit(String)
    }

    /// The two kinds of GitHub link: a closed list, which the link test pins.
    public enum Kind: String, CaseIterable, Sendable {
        case pullRequest
        case commit
    }

    /// The board whose repository it is.
    public let board: BoardName
    /// `owner/name`, as the board names it.
    public let repository: String
    public let target: Target

    /// A link to `target` on `repository`, for `board`: nil unless the repository is one
    /// GitHub could have, the number is a positive one, and the sha is 7 to 40 hex digits.
    public init?(board: BoardName, repository: String, target: Target) {
        guard Self.isRepository(repository) else { return nil }
        switch target {
        case .pullRequest(let number):
            guard number > 0 else { return nil }
            self.target = target
        case .commit(let sha):
            guard (7...40).contains(sha.count), sha.allSatisfy(\.isHexDigit), sha.allSatisfy(\.isASCII) else { return nil }
            self.target = .commit(sha.lowercased())
        }
        self.board = board
        self.repository = repository
    }

    /// The link an address on github.com is, when it is exactly a pull request or a commit of
    /// `repository`: https, no user, port, query or fragment, the owner and the name in any
    /// case, as GitHub takes them. Nil for any other address.
    public init?(_ url: URL, board: BoardName, repository: String) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
            parts.host == "github.com", parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil,
            parts.fragment == nil
        else { return nil }
        // As written, not decoded: '%35%32' is not 52.
        let path = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard path.count == 5, path[0].isEmpty, "\(path[1])/\(path[2])".lowercased() == repository.lowercased() else { return nil }
        switch path[3] {
        case "pull":
            guard let number = Int(path[4]), String(number) == path[4] else { return nil }
            self.init(board: board, repository: repository, target: .pullRequest(number))
        case "commit":
            self.init(board: board, repository: repository, target: .commit(path[4]))
        default:
            return nil
        }
    }

    public var kind: Kind {
        switch target {
        case .pullRequest: .pullRequest
        case .commit: .commit
        }
    }

    /// The address it opens, made from its checked parts.
    public var url: URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "github.com"
        switch target {
        case .pullRequest(let number): parts.path = "/\(repository)/pull/\(number)"
        case .commit(let sha): parts.path = "/\(repository)/commit/\(sha)"
        }
        // Letters, digits, '.', '-', '_' and slashes, on a host: always an address.
        guard let url = parts.url else { preconditionFailure("no link to \(parts.path) on github.com") }
        return url
    }

    /// What its button says: '#52', or a commit's first seven hex digits.
    public var label: String {
        switch target {
        case .pullRequest(let number): "#\(number)"
        case .commit(let sha): String(sha.prefix(7))
        }
    }

    /// What VoiceOver reads for its button, with where it goes.
    public var voiceOver: String {
        switch target {
        case .pullRequest(let number): "Pull request \(number) on GitHub. \(Self.opens)"
        case .commit(let sha): "Commit \(sha.prefix(7)) on GitHub. \(Self.opens)"
        }
    }

    /// The line on or under its button, which says what pressing it does before it does it.
    public static let opens = "Opens github.com in your browser"

    /// Whether `repository` is `owner/name` as GitHub could have it: an owner of 1 to 39
    /// letters, digits and hyphens that starts with a letter or digit, and a name of 1 to 100
    /// letters, digits, dots, hyphens and underscores, never `.` or `..`.
    public static func isRepository(_ repository: String) -> Bool {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let owner = parts.first, let name = parts.last else { return false }
        let ownerOK =
            (1...39).contains(owner.count) && owner.first.map { $0.isASCII && ($0.isLetter || $0.isNumber) } == true
            && owner.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        let nameOK =
            (1...100).contains(name.count) && name != "." && name != ".."
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
        return ownerOK && nameOK
    }
}
