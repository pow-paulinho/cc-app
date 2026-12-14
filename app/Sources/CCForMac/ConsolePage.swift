import AppKit

/// The one place that decides how a page of the console opens. The Studio's rows, the
/// pairing window's console link and every row of CC's menu come here, the menu's through
/// the Studio's own ``StudioActions/openPage``: today it opens the page in the default
/// browser, and a page opened inside the app would change only this.
@MainActor
enum ConsolePage {
    static func open(_ url: URL) {
        _ = NSWorkspace.shared.open(url)
    }
}
