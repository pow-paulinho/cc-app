import AppKit
import CCStudioModel

/// The one other place the app opens the browser (CC-36): a pull request or a commit of a
/// board's repository on github.com, which the owner chose to let the app open (2026-12-25),
/// and nothing else of GitHub. The address is the one a ``GitHubLink`` makes from its checked
/// parts, never one the board wrote; it is read back as a link of the same repository before
/// it goes, so that an address the link would not make is never opened.
@MainActor
enum GitHubPage {
    /// Opens a GitHub link in the default browser.
    static func open(_ link: GitHubLink) {
        let url = link.url
        guard GitHubLink(url, board: link.board, repository: link.repository) == link else { return }
        _ = NSWorkspace.shared.open(url)
    }
}
