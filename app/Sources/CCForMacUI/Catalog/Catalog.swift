import CCDesign
import CCTokens
import CoreGraphics
import SwiftUI

/// Every screen the app draws, each in the states a reviewer needs to see, with fixture data:
/// what RenderScreens draws to PNGs in CI, and what a window can open with
/// ``CCWindowController/show(_:state:)``.
///
/// A screen task adds its entry here, with a state for each case its screen must get right
/// (empty, loading, an error, long copy) and the fixture data that puts the screen in it.
/// The first entries are the token specimen and the canary of standard controls.
public enum CCCatalog {
    /// Every entry, in the order RenderScreens draws them. Their ids are unique.
    public static let entries: [CCCatalogEntry] =
        [CCSpecimen.entry, CCCanary.entry, CCPairingPage.entry, CCStudioPage.entry]
        + CCStudioPages.entries + [CCOnboardingPage.entry, CCNotificationsPage.entry, CCFindPage.entry, CCIslandPage.entry]
        // The Board page (CC-31), filters off and on.
        + [CCStudioBoardPage.entry]
        // The confirmation sheet (CC-29).
        + [CCWriteSheetPage.entry]
        // CC-33: a Done task's audit record and earlier events, below the fold of its page.
        + [CCStudioHistoryPage.entry]
        // New task, scoping and asking for access: the forms, and the pages that open them (CC-38).
        + [CCTaskFormPage.entry, CCTaskFormPage.pages]
        // CC-40: the confirmation sheet of each move of a task.
        + [CCMoveSheetPage.entry]
        // A plan's forms and editor, and the confirmation of each of its writes (CC-39).
        + [CCPlanSheetPage.entry, CCPlanSheetPage.writes]
        // CC-55: the Office, every paired board as a room on one floor.
        + [CCStudioOffice.entry]
        // CC-56: Orbit, the person at the centre and every board round them.
        + [CCStudioOrbit.entry]
        // CC-63: the Terminal, every board's sessions in one table.
        + [CCStudioTerminal.entry]
        // CC-77: Settings, each of its tabs.
        + [CCSettingsPage.entry]
        // Signing in (CC-37): the Account window.
        + [CCAccountPage.entry]
        // CC-75: the sheet of a new project and of a repository added, from the Account window.
        + [CCProjectSheetPage.entry]
        // CC-41: an owner's administration, its pages and the sheet of each change.
        + [CCAdminPages.entry, CCAdminSheetPage.entry]
        // CC-57: this Mac's agent sessions, the room's row and each board's page.
        + [CCSessionsPages.entry]
        // CC-60: a session's start through the gate, its sheet; a task's offer, and the session's place.
        + [CCSessionStartPages.sheets, CCSessionStartPages.entry]
        // CC-61: a session's terminal on its place, in each of its words.
        + [CCSessionTerminalPages.entry]

    /// The second size every state of a resizable window is drawn at, after the screen's
    /// minimum: 1440×960 points.
    public static let wideSize = CGSize(width: 1440, height: 960)

    /// The entry of a screen, by its id.
    public static func entry(_ id: String) -> CCCatalogEntry? {
        entries.first { $0.screen.id == id }
    }
}

/// A screen in the catalog, with its states.
public struct CCCatalogEntry: Sendable, Identifiable {
    public let screen: CCScreen
    /// The states the screen is drawn in, the first the one a window opens in by default.
    /// Their names are unique within the entry.
    public let states: [CCCatalogState]
    /// The screen's pictures show which control has focus, the default button and the
    /// selection, which an app draws as a person sees them only in its key window while it
    /// is the active app: RenderScreens fails a picture of it drawn any other way.
    public let showsFocus: Bool
    /// What the screen is drawn on, which RenderScreens finds in the band at the top of each
    /// picture and in the page's margin: the canvas, but for a sheet, whose view is drawn on
    /// bg-solid, as the sheet the app opens over a window is (CC-44).
    public let ground: CCColorToken
    /// The page's margin, halfway down, shows the ground: not where what the screen draws
    /// spreads across it, as the find panel's card's shadow does across the room round the
    /// card that holds it. RenderScreens looks for the ground in the band alone there.
    public let marginShowsGround: Bool
    /// Where in the page's margin RenderScreens looks for the ground: 16 points in from the
    /// left, or, in the Studio's window, in the canvas right of its panel (CC-70).
    public let margin: CCCatalogMargin

    public var id: String { screen.id }

    public init(
        screen: CCScreen, states: [CCCatalogState], showsFocus: Bool = false, ground: CCColorToken = .canvas,
        marginShowsGround: Bool = true, margin: CCCatalogMargin = .leading
    ) {
        self.screen = screen
        self.states = states
        self.showsFocus = showsFocus
        self.ground = ground
        self.marginShowsGround = marginShowsGround
        self.margin = margin
    }

    /// An entry drawn in the Studio's window, on a screen of the Studio's title and minimum
    /// size: its pictures show focus, and its margin is read right of the panel
    /// (``CCCatalogMargin/studio``). Every such entry is made here, so that a new one cannot
    /// miss where its margin lies; CatalogMarginTests fails one that is not.
    public static func studio(screen: CCScreen, states: [CCCatalogState]) -> CCCatalogEntry {
        CCCatalogEntry(screen: screen, states: states, showsFocus: true, margin: .studio)
    }

    /// The state of this name.
    public func state(named name: String) -> CCCatalogState? {
        states.first { $0.name == name }
    }
}

/// Where RenderScreens looks for a screen's ground in the page's margin: a column of each
/// picture, at half the picture's height, where nothing the screen draws in any of its states
/// reaches.
public enum CCCatalogMargin: Sendable {
    /// 16 points in from the left, halfway into a 32-point margin (space-8): every screen but
    /// those drawn in the Studio's window.
    case leading
    /// The Studio's window: the canvas strip right of its inset panel, 6 points in from the
    /// window's right edge, halfway across the strip. Nothing else lies there, by the layout's
    /// own constants:
    /// - The panel stops ``CCStudioPage/panelInset`` (space-3, 12 points) short of the window's
    ///   right edge, at every size, and clips what it holds to its rounded shape, focus outlines
    ///   and scroll bars with it.
    /// - Its shadow-sm reaches 4 points past the shape at most: CCDesign's Shadow.swift masks an
    ///   outer shadow at its offset (0 and 1), its spread (0) and three halves of its blur (2).
    ///   The column lies 6 points past the panel.
    /// - A part a Studio entry draws alone on the canvas, as studio-task-history-parts and
    ///   studio-session-terminal do, keeps space-6 (24 points) of canvas round it.
    ///
    /// Not 16 points in from the left, where every other screen's margin is read: that is the
    /// sidebar's foot, the This Mac card and the worlds' switcher, which grows with the card's
    /// sessions line (CC-57) above half a 640-point window.
    case studio

    /// The column, in pixels from the left, of a picture `width` pixels wide drawn at `scale`
    /// pixels a point.
    public func column(inWidth width: Int, scale: Int) -> Int {
        switch self {
        case .leading: Int(CCSpace.space8) * scale / 2
        case .studio: width - Int(CCStudioPage.panelInset) * scale / 2
        }
    }
}

/// One state of a screen: its name, and the screen's view in that state, with the fixture
/// data that puts it there.
public struct CCCatalogState: Sendable, Identifiable {
    /// A short name, unique within its entry, as it appears in each picture's file name.
    public let name: String
    private let make: @MainActor @Sendable () -> AnyView

    public var id: String { name }

    public init<Content: View>(_ name: String, @ViewBuilder view: @escaping @MainActor @Sendable () -> Content) {
        self.name = name
        self.make = { AnyView(view()) }
    }

    /// The screen in this state: a new view, with new fixture data, each time.
    @MainActor public func view() -> AnyView {
        make()
    }
}
