import AppKit
import CCStudioModel

/// The menus the app has while it is a regular app, with a window open: the app menu, Edit
/// with the standard shortcuts, and Window. AppKit's text fields answer Command-X, -C, -V,
/// -A and -Z only through the main menu, so a window without an Edit menu cannot paste.
///
/// SwiftUI gives an app its own main menu, Edit included, and that one stays: this menu is
/// installed only where the application has no Edit menu, as in a process that is not a
/// SwiftUI app, a test or a tool. SwiftUI's main menu has no Close in an app whose only
/// scene is a menu bar extra, as this app's: SwiftUI puts Close in a File menu it makes for
/// window scenes. So the controller also adds a File menu with Close, Command-W, to any main
/// menu without it, again each time SwiftUI makes its menu anew while a window is open, and
/// the window closes as every Mac window does. Once the app has set ``find``, the File menu
/// keeps Find…, Command-K, after Close the same way: the find panel (CC-24). Once it has set
/// ``settings``, the app menu keeps Settings…, Command-comma, the same way: the Settings window
/// (CC-77).
@MainActor
public enum CCMainMenu {
    /// Find…, Command-K: what opens the find panel over the Studio. The app sets it once, and
    /// the window controller keeps it in the File menu from then on. Nil adds nothing.
    public static var find: CCMenuCommand?

    /// What the window controller keeps in the main menu while a window is open: Close and,
    /// once the app set ``find``, Find…; and Settings…, once it set ``settings`` (CC-77).
    public static func keepFileMenu(in application: NSApplication) {
        addCloseIfMissing(in: application)
        if let find {
            addFindIfMissing(in: application, command: find)
        }
        if let settings {
            keepSettings(in: application, command: settings)
        }
    }

    // MARK: - CC-77

    /// Settings…, Command-comma: what opens the Settings window, from any of the app's windows.
    /// The app sets it once, and the window controller keeps it in the app menu from then on, as
    /// a Mac app has it. Nil adds nothing.
    public static var settings: CCMenuCommand?

    /// Keeps Settings…, Command-comma, running `command`: an item of the main menu that answers
    /// Command-comma already, as a Settings item SwiftUI makes would, runs it; with none, one goes
    /// in the app menu, after About and its line where the menu has them, with a line after it.
    public static func keepSettings(in application: NSApplication, command: CCMenuCommand) {
        guard let menu = application.mainMenu else { return }
        let run = #selector(CCMenuCommand.run(_:))
        let answering = allItems(menu).first { item in
            item.keyEquivalent == "," && item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
        }
        if let item = answering {
            if item.target !== command || item.action != run {
                item.target = command
                item.action = run
            }
            return
        }
        guard let app = menu.items.first?.submenu else { return }
        let settings = item(SettingsPresenter.menuText, run, ",")
        settings.target = command
        var index = 0
        let about = #selector(NSApplication.orderFrontStandardAboutPanel(_:))
        if let found = app.items.firstIndex(where: { $0.action == about }) {
            index = found + 1
            if index < app.numberOfItems, app.items[index].isSeparatorItem {
                index += 1
            } else {
                app.insertItem(.separator(), at: index)
                index += 1
            }
        }
        app.insertItem(settings, at: index)
        if index + 1 >= app.numberOfItems || !app.items[index + 1].isSeparatorItem {
            app.insertItem(.separator(), at: index + 1)
        }
    }

    /// Whether a menu, or a menu in it, answers Command-comma.
    public static func hasSettings(_ menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        return allItems(menu).contains { item in
            item.keyEquivalent == "," && item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
        }
    }

    /// Adds Find…, Command-K, to the File menu, after Close, unless an item of the main menu
    /// already answers Command-K.
    public static func addFindIfMissing(in application: NSApplication, command: CCMenuCommand) {
        guard let menu = application.mainMenu, !hasFind(menu) else { return }
        let find = item(MenuPresenter.findText, #selector(CCMenuCommand.run(_:)), "k")
        find.target = command
        if let file = menu.items.first(where: { $0.submenu?.title == "File" })?.submenu {
            file.addItem(find)
            return
        }
        let file = NSMenu()
        file.addItem(find)
        menu.insertItem(submenu(file, title: "File"), at: min(1, menu.numberOfItems))
    }

    /// Whether a menu, or a menu in it, answers Command-K.
    public static func hasFind(_ menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        return allItems(menu).contains { item in
            item.keyEquivalent == "k" && item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
        }
    }

    /// The Edit menu's actions and their shortcuts, as every Mac app has them.
    public static let editShortcuts: [(action: Selector, key: String, modifiers: NSEvent.ModifierFlags)] = [
        (Selector(("undo:")), "z", [.command]),
        (Selector(("redo:")), "z", [.command, .shift]),
        (#selector(NSText.cut(_:)), "x", [.command]),
        (#selector(NSText.copy(_:)), "c", [.command]),
        (#selector(NSText.paste(_:)), "v", [.command]),
        (#selector(NSText.selectAll(_:)), "a", [.command]),
    ]

    /// Installs the app menu, Edit and Window as the application's main menu, unless it
    /// already has an Edit menu: one with Paste, which SwiftUI's has.
    public static func installIfMissing(in application: NSApplication) {
        guard !hasEditMenu(application.mainMenu) else { return }
        let menu = NSMenu()
        menu.addItem(submenu(appMenu(), title: "CC"))
        menu.addItem(submenu(editMenu(), title: "Edit"))
        let window = windowMenu()
        menu.addItem(submenu(window, title: "Window"))
        application.mainMenu = menu
        application.windowsMenu = window
    }

    /// Adds Close, Command-W, to the application's main menu, in a File menu after the app
    /// menu, unless an item of the menu already closes the key window with Command-W.
    public static func addCloseIfMissing(in application: NSApplication) {
        guard let menu = application.mainMenu, !hasClose(menu) else { return }
        let close = item("Close", #selector(NSWindow.performClose(_:)), "w")
        if let file = menu.items.first(where: { $0.submenu?.title == "File" })?.submenu {
            file.insertItem(close, at: 0)
            return
        }
        let file = NSMenu()
        file.addItem(close)
        menu.insertItem(submenu(file, title: "File"), at: min(1, menu.numberOfItems))
    }

    /// Whether a menu, or a menu in it, closes the key window with Command-W.
    public static func hasClose(_ menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        return allItems(menu).contains { item in
            item.action == #selector(NSWindow.performClose(_:)) && item.keyEquivalent == "w"
                && item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
        }
    }

    /// Whether a menu, or a menu in it, has Paste: an Edit menu, whatever else it holds.
    public static func hasEditMenu(_ menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        return allItems(menu).contains { $0.action == #selector(NSText.paste(_:)) }
    }

    /// Whether a menu, or a menu in it, has every standard Edit action with its shortcut. A
    /// capital letter is the letter with Shift, as AppKit reads a key equivalent.
    public static func hasEditShortcuts(_ menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        let items = allItems(menu)
        return editShortcuts.allSatisfy { shortcut in
            items.contains { item in
                let key = item.keyEquivalent
                var modifiers = item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask)
                if key != key.lowercased() { modifiers.insert(.shift) }
                return item.action == shortcut.action && key.lowercased() == shortcut.key && modifiers == shortcut.modifiers
            }
        }
    }

    /// The main menu's titles, whether Edit has its shortcuts and whether Command-W closes
    /// the window, for the app's log.
    public static func describe(_ menu: NSMenu?) -> String {
        guard let menu else { return "none" }
        let titles = menu.items.map { $0.submenu?.title ?? $0.title }.joined(separator: ", ")
        return "\(titles); Edit shortcuts: \(hasEditShortcuts(menu) ? "all" : "missing"); Close: \(hasClose(menu) ? "Command-W" : "missing")"
            // CC-77
            + "; Settings: \(hasSettings(menu) ? "Command-comma" : "missing")"
    }

    private static func allItems(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in [item] + (item.submenu.map(allItems) ?? []) }
    }

    private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menu.title = title
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Hide CC", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item("Quit CC", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu()
        let titles = ["Undo", "Redo", "Cut", "Copy", "Paste", "Select All"]
        for (title, shortcut) in zip(titles, editShortcuts) {
            menu.addItem(item(title, shortcut.action, shortcut.key, shortcut.modifiers))
            if title == "Redo" { menu.addItem(.separator()) }
        }
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }
}

/// A menu item's target that runs what the app gave it: Find… and Settings… in the main menu. AppKit sends
/// a menu item's action on the main thread. Its action is `run(_:)`: NSObject already has a
/// `perform(_:)`, which a selector of that name would make ambiguous.
@MainActor
public final class CCMenuCommand: NSObject {
    private let action: @MainActor () -> Void

    public init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
        super.init()
    }

    @objc public func run(_ sender: Any?) {
        action()
    }
}
