import AppKit
import CCStudioModel

/// The one place the app opens the console in the browser, and only for a ``ConsoleLink``:
/// deciding and New task, the console's pages that write. Every other place but a
/// ``GitHubLink`` opens inside the app, in the Studio. The Studio's buttons and every row of
/// CC's menu come here through the Studio's own ``StudioActions/open``. The pairing window
/// opens none: it confirms the code in the app (CC-41). Nothing else opens a web address but
/// ``GitHubPage``, for a pull request or a commit of a board's repository on github.com
/// (CC-36); the one other address the app opens is the system's Notifications settings, a
/// pane of the Mac's own (``AppNotifications``).
@MainActor
enum ConsolePage {
    /// Opens a console link in the default browser.
    static func open(_ link: ConsoleLink, on links: StudioLinks) {
        open(links.url(link))
    }

    /// Opens the URL a console link made.
    private static func open(_ url: URL) {
        _ = NSWorkspace.shared.open(url)
    }
}
