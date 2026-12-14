import AppKit
import CCStudioModel

/// The one place the app opens the browser, and only for a ``ConsoleLink``: deciding,
/// pairing's Connect a machine and New task, the console's pages that write. Every other
/// place opens inside the app, in the Studio. The Studio's buttons and every row of CC's
/// menu come here through the Studio's own ``StudioActions/open``; the pairing window's
/// Connect a machine gives the URL its console link made (``PairingPresenter/consoleURL``).
@MainActor
enum ConsolePage {
    /// Opens a console link in the default browser.
    static func open(_ link: ConsoleLink, on links: StudioLinks) {
        open(links.url(link))
    }

    /// Opens the URL a console link made.
    static func open(_ url: URL) {
        _ = NSWorkspace.shared.open(url)
    }
}
