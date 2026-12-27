import Foundation

// The AI clients the guided setup connects (CC-82), in the console's words: pow/commitcycle
// apps/dashboard/src/lib/clients.ts, `CLIENTS`, `connectorLabel` and `setupPrompt`, and
// apps/dashboard/src/views/Welcome.vue for the lines around them. Pure: the connector's URL,
// which carries a key, passes through `install` into the sheet that shows it once, and is
// kept nowhere.

/// An AI client a connector is made for, as the console's Welcome lists them.
public enum SetupClient: String, CaseIterable, Hashable, Sendable {
    case claudeCode = "claude-code"
    case cursor
    case vscode
    case windsurf
    case codex
    case other

    /// The name every client registers the server under (clients.ts, `SERVER_NAME`).
    public static let serverName = "commitcycle"

    /// 'Claude Code' (clients.ts, `label`).
    public var label: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .cursor: "Cursor"
        case .vscode: "VS Code"
        case .windsurf: "Windsurf"
        case .codex: "Codex"
        case .other: "Another MCP client"
        }
    }

    /// One line under the label, so two editors with similar names are told apart (clients.ts, `hint`).
    public var hint: String {
        switch self {
        case .claudeCode: "In a terminal, VS Code or JetBrains"
        case .cursor: "The Cursor editor and its agent"
        case .vscode: "GitHub Copilot in agent mode"
        case .windsurf: "Windsurf and its Cascade agent"
        case .codex: "OpenAI’s Codex CLI and IDE extension"
        case .other: "Anything that takes a remote MCP server and can write files"
        }
    }

    /// How to add the connector to the client, with its URL in it: the console's first way that
    /// is text to paste (clients.ts, `install`). Its one-click links, Add to Cursor and Add to VS
    /// Code, are not offered, as the app opens no address but a pull request's or a commit's on
    /// github.com, so the way after it loses its "Or"; nor are its second ways, Codex's
    /// config.toml and another client's JSON, so that the key is on one Copy.
    public func install(_ url: String) -> SetupInstall {
        let server = Self.serverName
        switch self {
        case .claudeCode:
            // `--scope local` keeps the key out of anything committed (clients.ts).
            return SetupInstall(
                say: "In a terminal, inside the repository, run:",
                code: "claude mcp add --transport http \(server) \"\(url)\" --scope local", what: "command")
        case .cursor:
            return SetupInstall(
                say: "Add it by hand to ~/.cursor/mcp.json — your own file, not the repository’s .cursor/mcp.json:",
                code: Self.servers([("url", url)]), what: "settings")
        case .vscode:
            return SetupInstall(
                say: "From a terminal:",
                code: "code --add-mcp '{\"name\":\"\(server)\",\"type\":\"http\",\"url\":\"\(Self.escaped(url))\"}'", what: "command")
        case .windsurf:
            return SetupInstall(
                say: "In Cascade, open MCP servers → View raw config (~/.codeium/windsurf/mcp_config.json) and add:",
                code: Self.servers([("serverUrl", url)]), what: "settings")
        case .codex:
            return SetupInstall(say: "In a terminal, run:", code: "codex mcp add \(server) --url \"\(url)\"", what: "command")
        case .other:
            return SetupInstall(say: "Add a remote MCP server (Streamable HTTP) named \(server) with this URL:", code: url, what: "URL")
        }
    }

    /// What makes the client call the server for the first time: the call the page waits for
    /// (clients.ts, `reload`).
    public var reload: String {
        switch self {
        case .claudeCode: "Then start claude in that repository — or run /mcp in a session already open there — and it connects."
        case .cursor: "Cursor connects as soon as the server is added. If it shows as off, switch it on under Cursor Settings → MCP."
        case .vscode:
            "Open Copilot Chat in Agent mode with the repository open. If the server does not start on its own, run “MCP: List Servers” and start it."
        case .windsurf: "Save the file and press refresh in Cascade’s MCP panel."
        case .codex: "Then start codex in the repository; it connects when the session starts."
        case .other: "Restart the client or reconnect the server, so it calls it once."
        }
    }

    /// What a connector made for the client is called in the machines list (clients.ts,
    /// `connectorLabel`), cut to the 80 characters a label holds.
    public func connectorLabel(repo: String) -> String {
        "\(label) · \(repo)".cut(toUTF16: Self.labelLength)
    }

    /// The most UTF-16 code units of a machine's label the core sends: the board keeps 80.
    public static let labelLength = 80

    /// The prompt the setup hands over, to paste into the client (clients.ts, `setupPrompt`). It
    /// carries no key.
    public static func setupPrompt(_ board: BoardName) -> String {
        [
            "Set this repository up for CommitCycle (board \(board)), using the \(serverName) MCP server.",
            "Look at the codebase first, then propose three to five areas that would be dangerous for an agent to change,",
            "each with a reason I can disagree with. Show them to me one at a time and drop any I decline.",
            "Call cc_setup with the ones I accept, write the three files it returns exactly as it says, and tell me what you wrote.",
        ].joined(separator: " ")
    }

    /// What each file of a setup is (Welcome.vue, `FILE_NOTES`).
    public static func note(on path: String) -> String? {
        switch path {
        case ".zones/zones.yml": "The zone map — the areas that are dangerous to change, and who approves access to each."
        case ".zones/board.json": "Which board this repository answers to."
        case "AGENTS.md":
            "A block inside AGENTS.md — how the next agent to open the repository learns all of this exists. Everything outside the markers stays yours."
        default: nil
        }
    }

    /// `{"mcpServers": {"commitcycle": {…}}}` as `JSON.stringify(value, null, 2)` writes it: the
    /// shape the console's settings snippets have.
    static func servers(_ fields: [(String, String)]) -> String {
        let inner = fields.map { "      \"\($0.0)\": \"\(escaped($0.1))\"" }.joined(separator: ",\n")
        return "{\n  \"mcpServers\": {\n    \"\(serverName)\": {\n\(inner)\n    }\n  }\n}"
    }

    /// A string as JSON writes it inside its quotes: a URL's quotes and backslashes, which a URL
    /// the core takes has none of, escaped all the same.
    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// How to add a connector to a client: what to do, in the console's words, and the text to paste,
/// with the connector's URL in it.
public struct SetupInstall: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// 'In a terminal, inside the repository, run:'.
    public let say: String
    /// The command or the settings, the URL in them: what Copy puts on the pasteboard.
    public let code: String
    /// What the text is, for VoiceOver: 'command', 'settings', 'URL'.
    public let what: String

    /// The connector's URL is in `code`: no description, debug description or dump prints it.
    public var description: String { "the \(what), redacted" }
    public var debugDescription: String { "SetupInstall(\(description))" }
    public var customMirror: Mirror { Mirror(self, children: ["say": say, "code": "redacted", "what": what]) }
}
