import Foundation

/// The console's pages the Studio's rows open, each for one board. `?board=` holds
/// `tenant/repo` with its slash, as the console's `boardFromLink` reads it; `/board#<id>`
/// opens a task's drawer, `/board#new` opens intake, and `/requests` and `/zones` are pages.
public struct StudioLinks: Sendable, Equatable {
    /// The console's address, such as https://dash.commitcycle.com.
    public let base: String
    private let parts: URLComponents

    /// Links on the console at `base`: nil unless it is an http or https address with a host.
    public init?(base: String) {
        guard let parts = URLComponents(string: base), let scheme = parts.scheme?.lowercased(),
            scheme == "https" || scheme == "http", parts.host?.isEmpty == false
        else { return nil }
        self.base = base
        self.parts = parts
    }

    /// The board and its counts: `<base>/board?board=<t>/<r>`.
    public func board(_ board: BoardName) -> URL {
        page("/board", board)
    }

    /// A task's drawer on the board: `<base>/board?board=<t>/<r>#<id>`.
    public func task(_ id: String, on board: BoardName) -> URL {
        page("/board", board, fragment: id)
    }

    /// New task in the console, which opens the board's intake: `<base>/board?board=<t>/<r>#new`.
    public func newTask(on board: BoardName) -> URL {
        page("/board", board, fragment: "new")
    }

    /// The board's access requests: `<base>/requests?board=<t>/<r>`.
    public func requests(_ board: BoardName) -> URL {
        page("/requests", board)
    }

    /// The board's zone map: `<base>/zones?board=<t>/<r>`.
    public func zones(_ board: BoardName) -> URL {
        page("/zones", board)
    }

    private func page(_ path: String, _ board: BoardName, fragment: String? = nil) -> URL {
        var link = parts
        link.path = path
        link.queryItems = [URLQueryItem(name: "board", value: board.description)]
        link.fragment = fragment
        // A path that starts with a slash, on an address with a host, always makes a URL:
        // URLComponents encodes whatever the query and the fragment hold.
        guard let url = link.url else { preconditionFailure("no link to \(path) on \(base)") }
        return url
    }
}
