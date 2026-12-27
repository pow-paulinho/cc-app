import AppKit
import CCBoardView
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The Studio's window: one room for each paired board, where every row opens its page inside
/// the app, and nothing opens the console (CC-41).
public enum CCStudioPage {
    /// The console's frame: a 250-point sidebar beside the room, wide enough that every row
    /// of the room reads whole. The console folds its sidebar away under 880 points; the
    /// Studio never does, so its smallest width is above that.
    public static let screen = CCScreen(id: "studio", title: "CC", minimumSize: CGSize(width: 960, height: 640))

    /// Every state the task names, with fixture data, for RenderScreens.
    public static let entry = CCCatalogEntry.studio(screen: screen, states: CCStudioStates.all)

    /// The sidebar's width, as the console's (app.css, `.cc-sidebar`).
    static let sidebarWidth: CGFloat = 250
    /// The canvas the inset panel leaves above it, below it and at its right, between it and
    /// the window's edges: space-3. RenderScreens reads the Studio's margin in the strip at its
    /// right (``CCCatalogMargin/studio``).
    static let panelInset = CCSpace.space3
    /// The top bar's height, as the console's (app.css, `.cc-topbar`): 56 points.
    static let topBarHeight = CCSpace.space12 + CCSpace.space2
    /// An icon beside a row's words.
    static let iconSize = CCSpace.space4
    /// How often, and how far apart, a page's title or the room's row that opened a page is
    /// given focus as the panel changes: the control that had it leaves the window, and AppKit
    /// gives focus out again as it goes, maybe after the panel asked for it. A fifth of a
    /// second, before a person's next key.
    static let focusAttempts = 5
    static let focusRetry: Duration = .milliseconds(50)
    /// How long after asking for focus the Studio looks where it went, for the trace.
    static let focusSettle: Duration = .milliseconds(10)
    /// The keys pressed and the clicks given in the Studio's window: focus the Studio gives as
    /// a panel changes stops moving at the person's first one after it began, so a Tab right
    /// after Return, or after Escape, stays where it put focus.
    @MainActor static var inputs = 0
}

/// What has keyboard focus in the Studio's window, one value for the whole window: a board
/// of the sidebar, the title of the page shown, or a row of the room that opens a page. One
/// value, so that the window's default focus can be the page's title while a page shows,
/// and the row that opened the page once Back closes it, wherever focus went as the control
/// that had it left the window.
enum StudioFocus: Hashable {
    case board(BoardName)
    case title(Place)
    case row(Place)
    /// A control of the Office (CC-55), by what it is and the item it is of, never by the place
    /// it opens: a board's bubbles all open its access requests.
    case office(OfficeSpot)
    /// A control of Orbit (CC-56), by what it draws: a board's body, an item's key, or the end
    /// of a ring, never by the place it opens, which several of them can share.
    case orbit(OrbitPicture.Stop)
    /// A line of the Terminal (CC-63), by what it is: a request, a task In Review, a session or
    /// an event, never by the place it opens, which several lines share; or its cc> line.
    case terminal(TerminalLayout.Stop)
    /// A question of the room's Waiting list (CC-67), by its session's id, never by the place it
    /// opens: two sessions on one task open the same, and a session with no task opens the
    /// board's agent sessions, as the room's own row does.
    case question(String)
}

/// Where a focusable control lies in its window, to give it keyboard focus as Tab does.
/// SwiftUI moves focus it is asked for only while focus is already in the window's content
/// (``CCOnboardingWindow`` meets the same): as a page opens from the row pressed, or the room
/// shows again as Back closes the page, the control that had focus leaves the window, AppKit
/// gives focus to the first board, and the page's title, or the row, is asked for in vain.
/// The anchor is an AppKit view under the control; ``takeFocus()`` makes the view SwiftUI
/// keeps in the window's key view loop for the control, the one that lies over it, the
/// window's first responder, as Tab would. SwiftUI's views in the key view loop are those of
/// the window's last calculation of it: a page, or a room, shown since has none, and the
/// window calculates the loop again first.
@MainActor
final class StudioFocusAnchor {
    fileprivate weak var view: NSView?
    /// What the anchor lies under, for ``CCStudioFocusTrace``.
    let name: String

    nonisolated init(_ name: String) {
        self.name = name
    }

    /// How much of the control a view in the key view loop covers to stand for it.
    private static let cover: CGFloat = 0.5

    /// The window's first responder, where the anchor is in a window.
    var firstResponder: NSResponder? {
        view?.window?.firstResponder
    }

    /// Whether the window's first responder is the view that stands for the control.
    var hasFocus: Bool {
        guard let view, let responder = view.window?.firstResponder as? NSView else { return false }
        return Self.lies(responder, over: view)
    }

    /// Gives the control focus as a page opens, or as the room shows again: asks SwiftUI for
    /// it, a turn of the main actor after the panel's views are in the window, then AppKit,
    /// through ``takeFocus()``, a few times, as AppKit can give focus out again while the
    /// panel's old views leave the window. Where SwiftUI holds the control as focused while
    /// AppKit's focus is elsewhere, it is asked through no focus first, so that it moves focus
    /// again. Given `reset`, which asks SwiftUI to give focus to its default in the control's
    /// focus scope, every other attempt asks that in AppKit's place. It stops at the person's
    /// first key or click after it began: focus is theirs to move from then on. Each step is
    /// noted in ``CCStudioFocusTrace``.
    func settleFocus(
        on wanted: StudioFocus, get: () -> StudioFocus?, set: (StudioFocus?) -> Void, reset: (() -> Void)? = nil
    ) async {
        let inputs = CCStudioPage.inputs
        for attempt in 0..<CCStudioPage.focusAttempts {
            if attempt > 0 { try? await Task.sleep(for: CCStudioPage.focusRetry) }
            await Task.yield()
            guard !Task.isCancelled else { return }
            let said = "\(name), attempt \(attempt)"
            // Checked again before each move of focus: a key can come in at any turn.
            let theirs: () -> Bool = {
                guard CCStudioPage.inputs != inputs else { return false }
                CCStudioFocusTrace.note("\(said): the person pressed a key or clicked; focus stays where they put it")
                return true
            }
            if theirs() { return }
            if get() == wanted, hasFocus {
                CCStudioFocusTrace.note("\(said): has focus")
                continue
            }
            CCStudioFocusTrace.note("\(said): focus \(String(describing: get())), first responder \(CCStudioFocusTrace.describe(firstResponder))")
            if get() == wanted {
                set(nil)
                await Task.yield()
                if theirs() { return }
            }
            set(wanted)
            await Task.yield()
            CCStudioFocusTrace.note(
                "\(said): asked SwiftUI; focus \(String(describing: get())), first responder \(CCStudioFocusTrace.describe(firstResponder))")
            if theirs() { return }
            if !hasFocus, let reset, attempt % 2 == 1 {
                reset()
                await Task.yield()
                CCStudioFocusTrace.note(
                    "\(said): asked SwiftUI for its default focus in the scope; focus \(String(describing: get())), "
                        + "first responder \(CCStudioFocusTrace.describe(firstResponder))")
            } else if !hasFocus {
                takeFocus()
            }
            try? await Task.sleep(for: CCStudioPage.focusSettle)
            CCStudioFocusTrace.note(
                "\(said): a moment later; focus \(String(describing: get())), first responder \(CCStudioFocusTrace.describe(firstResponder))")
        }
    }

    /// Gives the control keyboard focus, unless it has it. False while it is not in a window
    /// yet, or no view that takes focus lies over it, even once the window has calculated its
    /// key view loop again.
    @discardableResult
    func takeFocus() -> Bool {
        takeFocus(recalculating: true)
    }

    private func takeFocus(recalculating: Bool) -> Bool {
        guard let view, let window = view.window else {
            CCStudioFocusTrace.note("\(name): not in a window")
            return false
        }
        let responder = window.firstResponder as? NSView
        if let responder, Self.lies(responder, over: view) { return true }
        // The way Tab goes: along the key view loop from the control that has focus.
        var next = (responder ?? window.contentView)?.nextValidKeyView
        var seen: Set<ObjectIdentifier> = []
        while let candidate = next, seen.insert(ObjectIdentifier(candidate)).inserted {
            if Self.lies(candidate, over: view) { return move(to: candidate, in: window, found: "along the key view loop") }
            next = candidate.nextValidKeyView
        }
        // Failing that, any view in the window that takes focus and lies over the control.
        var root: NSView? = window.contentView
        while let parent = root?.superview { root = parent }
        let control = view.convert(view.bounds, to: nil)
        var best: (view: NSView, share: CGFloat)?
        func visit(_ candidate: NSView) {
            if candidate.acceptsFirstResponder, Self.lies(candidate, over: view) {
                let share = Self.share(of: candidate.convert(candidate.bounds, to: nil), and: control)
                if share > (best?.share ?? 0) { best = (candidate, share) }
            }
            candidate.subviews.forEach(visit)
        }
        if let root { visit(root) }
        if let target = best?.view { return move(to: target, in: window, found: "in the window") }
        // No view stands for the control: the window's key view loop is older than it. The
        // window calculates the loop again, as it did when it opened, and looks once more.
        guard recalculating else {
            CCStudioFocusTrace.note("\(name): no view lies over it, with the key view loop calculated again")
            return false
        }
        window.recalculateKeyViewLoop()
        CCStudioFocusTrace.note("\(name): no view lay over it; the window calculated its key view loop again")
        return takeFocus(recalculating: false)
    }

    /// Makes `target` the window's first responder, and notes what AppKit answered. Where
    /// AppKit refuses, the window gives up its first responder first and is asked again: the
    /// control that has focus may refuse to give it up while its panel changes, or the target
    /// may refuse to take it. Where the target refuses even then, focus goes back where it was.
    private func move(to target: NSView, in window: NSWindow, found: String) -> Bool {
        let before = window.firstResponder
        let took = window.makeFirstResponder(target)
        let after = window.firstResponder
        CCStudioFocusTrace.note(
            "\(name): makeFirstResponder(\(CCStudioFocusTrace.describe(target)), found \(found)) answered \(took); "
                + "first responder \(CCStudioFocusTrace.describe(before)) then \(CCStudioFocusTrace.describe(after)); "
                + "the target accepts first responder \(target.acceptsFirstResponder), can become key view \(target.canBecomeKeyView), "
                + "the one before accepts \(before?.acceptsFirstResponder ?? false)")
        if took, after === target { return true }
        guard !took else { return false }
        let cleared = window.makeFirstResponder(nil)
        let again = cleared && window.makeFirstResponder(target)
        CCStudioFocusTrace.note(
            "\(name): with no first responder first, makeFirstResponder(nil) answered \(cleared), then the target \(again); "
                + "first responder \(CCStudioFocusTrace.describe(window.firstResponder))")
        if again, window.firstResponder === target { return true }
        if cleared, window.firstResponder !== before, let before { _ = window.makeFirstResponder(before) }
        return false
    }

    /// Whether `candidate` stands for the control the anchor lies under: not the anchor, nor
    /// what holds it, as AppKit's views round the anchor lie where it does.
    private static func lies(_ candidate: NSView, over anchor: NSView) -> Bool {
        !anchor.isDescendant(of: candidate)
            && share(of: candidate.convert(candidate.bounds, to: nil), and: anchor.convert(anchor.bounds, to: nil)) > cover
    }

    /// How much two frames lie over each other, from 0 to 1: their common area over the
    /// larger one's.
    static func share(of one: CGRect, and other: CGRect) -> CGFloat {
        let common = one.intersection(other)
        let larger = max(one.width * one.height, other.width * other.height)
        guard !common.isNull, larger > 0 else { return 0 }
        return common.width * common.height / larger
    }
}

/// The steps the Studio takes to give a page's title, or the room's row Back returns to,
/// keyboard focus: what it asked SwiftUI and AppKit, what they answered, and where focus was
/// after. Nothing records them in the app: a test sets ``record``, for the record of a run
/// whose focus went astray.
public enum CCStudioFocusTrace {
    /// Takes each step's line, while set.
    @MainActor public static var record: (@MainActor (String) -> Void)?

    @MainActor static func note(_ line: @autoclosure () -> String) {
        guard let record else { return }
        record(line())
    }

    /// A responder as the trace names it: its class, and where it lies in its window.
    @MainActor public static func describe(_ responder: NSResponder?) -> String {
        guard let responder else { return "nothing" }
        guard let view = responder as? NSView else { return "\(type(of: responder))" }
        let frame = view.window == nil ? view.frame : view.convert(view.bounds, to: nil)
        return "\(type(of: view)) (\(Int(frame.minX)), \(Int(frame.minY))) \(Int(frame.width))x\(Int(frame.height))"
    }
}

/// The AppKit view under a control that its ``StudioFocusAnchor`` finds it by: empty, and
/// never a responder itself.
struct StudioFocusAnchorView: NSViewRepresentable {
    let anchor: StudioFocusAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}

/// The Studio of a model: the app's, or a fixture of the catalog. It draws the model's
/// screen again each time the model says it changed, and each second, so that the times it
/// shows count on while the window is open.
public struct CCStudioView: View {
    @StateObject private var observer: StudioObserver

    public init(model: any StudioViewModel) {
        _observer = StateObject(wrappedValue: StudioObserver(model))
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            CCStudioContent(
                screen: observer.model.screen, actions: observer.model.actions,
                select: { board in observer.model.select(board) },
                showMore: { more in observer.model.showMore(more.list, of: more.board) },
                back: { observer.model.back() },
                filter: { board, filters in observer.model.filter(board, filters) },
                turn: { turn in observer.model.turn(turn) })
        }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class StudioObserver: ObservableObject {
    let model: any StudioViewModel

    init(_ model: any StudioViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

/// The Studio: a ``StudioScreen`` as the person sees it, in the console's frame. The words,
/// the rows and what each opens are the screen's; this lays them out and hands each press
/// to one of the four actions. Pressing a board in the sidebar shows its room: the window's
/// own way between its boards, which leaves it for nothing.
///
/// The sidebar and the room are each a focus section, so Tab reads the window a column at a
/// time, as the console's sidebar and page do: the sidebar from the top, its boards, then
/// the This Mac card and the appearance control at its foot, then the room from its top bar
/// down. Without them SwiftUI orders the window's keys by position across both columns, and
/// the sidebar's foot fell among the room's rows.
///
/// With keyboard navigation on, the window opens with focus on the first board, the first
/// stop in that order: not on This Mac's Pair a board…, which Return would have pressed.
///
/// Each control that has focus draws the design system's outline round it (`ccFocusRing`),
/// which lies outside the control: every column, card and scroll view leaves its controls
/// that much room, so that the outline is never cut, and each scroll view scrolls the
/// control that takes focus into sight (`ccScrollsToFocus`).
public struct CCStudioContent: View {
    let screen: StudioScreen
    let actions: StudioActions
    let select: @MainActor (BoardName) -> Void
    let showMore: @MainActor (MoreRow) -> Void
    let back: @MainActor () -> Void
    /// Narrows a board's Board page to the filters its bar sets (CC-31).
    let filter: @MainActor (BoardName, BoardList.Filters) -> Void
    /// Turns a list of a page to one of its pages, as its Previous and Next do (CC-72).
    let turn: @MainActor (ListTurn) -> Void
    @FocusState private var focus: StudioFocus?
    /// Raised each time a board of the sidebar takes focus while a page shows: the page goes
    /// back to its top, so that Tab comes back to it at Back, then its title, in reading order.
    @State private var sidebarTookFocus = 0

    public init(
        screen: StudioScreen, actions: StudioActions, select: @escaping @MainActor (BoardName) -> Void,
        showMore: @escaping @MainActor (MoreRow) -> Void = { _ in }, back: @escaping @MainActor () -> Void = {},
        filter: @escaping @MainActor (BoardName, BoardList.Filters) -> Void = { _, _ in },
        turn: @escaping @MainActor (ListTurn) -> Void = { _ in }
    ) {
        self.screen = screen
        self.actions = actions
        self.select = select
        self.showMore = showMore
        self.back = back
        self.filter = filter
        self.turn = turn
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar.focusSection()
            panel.focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(CCColor.textPrimary)
        .font(CCTextStyle.body.font)
        .background(CCColor.canvas)
        // The room after Back gives focus to the row that opened the page, not the first
        // board. While a page shows, none: the page gives its title focus itself, a turn of
        // the main actor after it is in the window (StudioPageView), and SwiftUI's default
        // focus does not compete with it.
        .defaultFocus($focus, screen.page == nil ? defaultFocus : nil)
        // A window that opens on the room gives focus to its first board, or the row; one
        // that opens on a page, to its title, as the page does.
        .onAppear { if screen.page == nil { focus = defaultFocus } }
        .onChange(of: focus) { focus in
            if case .board? = focus, screen.page != nil { sidebarTookFocus &+= 1 }
        }
    }

    /// Where focus goes when nothing has it: the page's title, the row that opened the page
    /// Back closed, or the first board. The root asks for it only while the room shows.
    private var defaultFocus: StudioFocus? {
        if let page = screen.page { return StudioFocus.title(page.place) }
        if let row = screen.focusOnReturn {
            // CC-67: a question takes focus by its session's id.
            if let question = screen.room?.question(returningTo: row) { return StudioFocus.question(question.id) }
            return StudioFocus.row(row)
        }
        return screen.boards.first.map { StudioFocus.board($0.board) }
    }

    /// The canvas, with no background of its own: the logo, the boards, and at its foot the
    /// This Mac card, the worlds' switcher while there are two worlds or more (CC-50), and the
    /// appearance control.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            StudioLogo()
                .padding(CCSpace.space4)
            // No title over an empty list: the room says no board is paired.
            if !screen.boards.isEmpty {
                Text(StudioScreen.boardsTitle)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .padding(.horizontal, CCSpace.space4)
                    .padding(.bottom, CCSpace.space2)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(spacing: CCSpace.space1) {
                    ForEach(screen.boards) { row in
                        StudioBoardButton(row: row, isFocused: focus == .board(row.board)) { select(row.board) }
                            .focused($focus, equals: .board(row.board))
                    }
                }
                .padding(.horizontal, CCSpace.space2)
                // Room for the focus outline of the first board and the last, which the
                // scroll view would cut: as much as the outline reaches out.
                .padding(.vertical, CCSpace.space1)
            }
            .ccScrollsToFocus()
            footer
        }
        .frame(width: CCStudioPage.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The This Mac card, the worlds' switcher and the appearance control. The switcher is a
    /// choice of how the window draws the boards, as the appearance is of its colours, and lies
    /// beside it (CC-55): after the boards, so that the window opens with focus on the first board
    /// and Tab goes round the sidebar in reading order from there.
    private var footer: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            StudioThisMac(card: screen.thisMac, pair: { actions.showPairing() }, notifications: { actions.showNotifications() })
            if let worlds = screen.worlds {
                StudioWorldControl(switcher: worlds) { actions.perform($0) }
            }
            StudioAppearanceControl(selected: screen.appearance) { actions.setAppearance($0) }
        }
        .padding(CCSpace.space3)
    }

    /// The page open over the room, the room, or what the window says while no board is
    /// paired, on the inset panel; while the world is not Rooms, the world in the room's place
    /// (CC-50). Each page is a view of its own, as the room is: a page
    /// that takes another's place opens as one does over the room, at its top, with an
    /// anchor of its own for its title's focus.
    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        return Group {
            if let page = screen.page {
                StudioPage(
                    page: page, actions: actions, back: back, focus: $focus, toTop: sidebarTookFocus,
                    filter: { filters in if let board = page.board?.board { filter(board, filters) } }, turn: turn
                )
                .id(page.place)
            } else if let room = screen.room {
                StudioRoom(room: room, actions: actions, showMore: showMore, focus: $focus, returnTo: screen.focusOnReturn)
            } else if let empty = screen.empty {
                StudioEmptyRoom(empty: empty) { actions.showPairing() }
            } else if let world = screen.world {
                // A world other than Rooms (CC-50): every paired board at once, in the room's place.
                StudioWorld(screen: world, emit: { actions.perform($0) }, focus: $focus, returnTo: screen.focusOnReturn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(shape)
        .background {
            shape.fill(CCColor.bgElev1).ccShadow(.shadowSm, in: shape)
        }
        .overlay { shape.strokeBorder(CCColor.border) }
        .padding([.top, .bottom, .trailing], CCStudioPage.panelInset)
    }
}

/// The CC logo, in the file for the theme the window is drawn in, still: the Studio's
/// sidebar shows it, and the onboarding's first step, taller.
struct StudioLogo: View {
    /// Its height, in points; its width keeps the art's proportions.
    var height = CCSpace.space6
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let logo: CCLogo = colorScheme == .dark ? .logoOnDark : .logo
        let aspect = CGFloat(logo.art.width / logo.art.height)
        CCLogoView(logo).frame(width: height * aspect, height: height)
    }
}

// MARK: - The sidebar

/// A paired board: pressed, the window shows its room. The board shown is raised onto a
/// card of its own, in the primary text colour, as the console's sidebar marks its page.
/// The repo is the line, and the tenant sits under it, each cut at its end, as the
/// console's sidebar sets a board (app.css, `.sb-board-repo` and `.sb-board-project`): a
/// long name keeps the start of each half, and the whole name shows under the pointer.
/// 'N waiting' sits beside the tenant, so that the repo keeps the row's whole width, and
/// 'Not paired any more' in its place, in the danger tone, once the board's key stopped working.
struct StudioBoardButton: View {
    let row: BoardRow
    /// The board has keyboard focus: the sidebar binds it, to open the window on the first.
    let isFocused: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(row.board.repo)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                    Text(row.board.tenant)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let waiting = row.waiting {
                        Text(waiting)
                            .ccTextStyle(.small, color: CCColor.primaryText)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, CCSpace.space2)
                            .background(CCColor.primarySoft, in: Capsule())
                            .layoutPriority(1)
                    }
                    if let notPaired = row.notPaired {
                        Text(notPaired)
                            .ccTextStyle(.small, color: StudioTone.danger.color)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, CCSpace.space2)
                            .background(StudioTone.danger.soft, in: Capsule())
                            .layoutPriority(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CCSpace.space3)
            .padding(.vertical, CCSpace.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioBoardStyle(isSelected: row.isSelected))
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
        .help(row.text)
        .accessibilityLabel(row.voiceOver)
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
    }
}

/// A board's row: the board shown on a raised card, bg-elev-1 in light and bg-elev-2 in
/// dark, another under the pointer on bg-hover.
struct StudioBoardStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        StudioBoardBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct StudioBoardBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        configuration.label
            .ccTextStyle(.body, color: isSelected ? CCColor.primaryText : CCColor.textSecondary)
            .background {
                if isSelected {
                    shape.fill(colorScheme == .dark ? CCColor.bgElev2 : CCColor.bgElev1).ccShadow(.shadowSm, in: shape)
                } else if isHovered || configuration.isPressed {
                    shape.fill(CCColor.bgHover)
                }
            }
            .overlay { shape.strokeBorder(isSelected ? CCColor.border : Color.clear) }
            .onHover { isHovered = $0 }
    }
}

/// This Mac: whether the core runs and which, what this Mac's keys can do, Pair a board…,
/// and Notifications…, side by side where they fit and one over the other where they do not.
struct StudioThisMac: View {
    let card: ThisMacCard
    let pair: () -> Void
    let notifications: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(card.title).ccTextStyle(.h4)
                Text(card.core)
                    .ccTextStyle(.small, color: card.coreTone == .warning ? CCColor.warning : CCColor.textSecondary)
                // CC-57: this Mac's sessions, and the terminals the app's herdr-core keeps.
                if let sessions = card.sessions {
                    Text(sessions)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(card.note)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CCSpace.space2) { buttons }
                VStack(alignment: .leading, spacing: CCSpace.space2) { buttons }
            }
        }
        .padding(CCSpace.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(CCColor.bgElev1) }
        .overlay { shape.strokeBorder(CCColor.border) }
    }

    @ViewBuilder private var buttons: some View {
        Button(card.pair, action: pair)
            .buttonStyle(.cc(.outline, size: .small))
            .fixedSize()
        Button(card.notifications, action: notifications)
            .buttonStyle(.cc(.outline, size: .small))
            .fixedSize()
    }
}

/// System, Light and Dark: the appearance of every window of the app, as the console's
/// theme toggle sets the console's. Its border and its options lie space-2 apart, so that the
/// focus outline of one, which reaches space-1 out, touches neither the border nor the next;
/// the border's corners are the options' grown by as much, so that they run parallel.
struct StudioAppearanceControl: View {
    let selected: Appearance
    let choose: (Appearance) -> Void

    var body: some View {
        let outer = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        HStack(spacing: CCSpace.space2) {
            ForEach(Appearance.allCases, id: \.self) { appearance in
                StudioAppearanceButton(appearance: appearance, isSelected: appearance == selected) { choose(appearance) }
            }
        }
        .padding(CCSpace.space2)
        .overlay { outer.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(StudioScreen.appearanceTitle)
    }
}

struct StudioAppearanceButton: View {
    let appearance: Appearance
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        Button(action: choose) {
            Text(appearance.label)
                .ccTextStyle(.small, color: isSelected ? CCColor.textPrimary : CCColor.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, CCSpace.space1)
                .background {
                    if isSelected {
                        shape.fill(CCColor.bgElev1).ccShadow(.shadowSm, in: shape)
                    }
                }
                .overlay { shape.strokeBorder(isSelected ? CCColor.border : Color.clear) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ccFocusRing(cornerRadius: CCRadius.radiusMd)
        .accessibilityLabel(appearance.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - The room

/// A board's room: the top bar with its name, its last read and New task in the console,
/// then the line about its state, its counts, its tasks In Progress, what waits, and its
/// Board page, zones and plans.
struct StudioRoom: View {
    let room: Room
    let actions: StudioActions
    let showMore: @MainActor (MoreRow) -> Void
    /// The window's focus: the row that opens a page with keyboard focus is one value of it.
    @FocusState.Binding var focus: StudioFocus?
    /// The place of the row that opened the page Back closed: it takes focus as the room
    /// shows again, so that the keyboard goes on from where it was.
    var returnTo: Place? = nil
    /// Where that row lies.
    @State private var returnAnchor = StudioFocusAnchor("the row Back returns to")

    /// The anchor of the row that opens `place`: the room's, for the row Back returns to.
    private func anchor(for place: Place) -> StudioFocusAnchor? {
        place == returnTo ? returnAnchor : nil
    }

    /// The question Back returns to (CC-67), by its session's id: the first that opens the
    /// session's place Back closed.
    private var returnQuestion: String? {
        room.question(returningTo: returnTo)?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(CCColor.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: CCSpace.space6) {
                    if let notice = room.notice {
                        StudioNotice(notice: notice, actions: actions)
                    }
                    if let loading = room.loading {
                        HStack(spacing: CCSpace.space2) {
                            if loading.isBusy {
                                ProgressView().controlSize(.small)
                            }
                            Text(loading.text).ccTextStyle(.body, color: CCColor.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let counts = room.counts {
                        StudioCounts(counts: counts)
                    }
                    if let list = room.inProgress {
                        StudioSection(title: list.title, count: list.count) {
                            ForEach(list.rows.keyed) { keyed in
                                StudioTaskButton(
                                    row: keyed.row, isFirst: keyed.offset == 0, isFocused: focus == .row(keyed.row.place),
                                    anchor: anchor(for: keyed.row.place)
                                ) {
                                    actions.open(keyed.row.place)
                                }
                                .focused($focus, equals: .row(keyed.row.place))
                            }
                            if let empty = list.empty {
                                StudioEmptyLine(text: empty)
                            }
                            if let more = list.more {
                                StudioMoreButton(row: more, isFirst: list.rows.isEmpty) { showMore(more) }
                            }
                        }
                    }
                    if let waiting = room.waiting {
                        StudioSection(title: waiting.title, count: waiting.count) {
                            if let requests = waiting.requests {
                                StudioLinkButton(
                                    row: requests, icon: .key01, isFirst: true, isFocused: focus == .row(requests.place),
                                    anchor: anchor(for: requests.place)
                                ) {
                                    actions.open(requests.place)
                                }
                                .focused($focus, equals: .row(requests.place))
                            }
                            // CC-67: the questions of the sessions the person started, each opening its session.
                            ForEach(waiting.questions.keyed) { keyed in
                                StudioQuestionButton(
                                    row: keyed.row, isFirst: keyed.offset == 0 && waiting.requests == nil,
                                    isFocused: focus == .question(keyed.row.id),
                                    anchor: keyed.row.id == returnQuestion ? returnAnchor : nil
                                ) {
                                    actions.open(keyed.row.place)
                                }
                                .focused($focus, equals: .question(keyed.row.id))
                            }
                            if let note = waiting.questionsNote {
                                StudioQuestionsNote(text: note)
                            }
                            ForEach(waiting.review.keyed) { keyed in
                                StudioTaskButton(
                                    row: keyed.row, isFirst: keyed.offset == 0 && waiting.requests == nil && waiting.questions.isEmpty,
                                    isFocused: focus == .row(keyed.row.place), anchor: anchor(for: keyed.row.place)
                                ) {
                                    actions.open(keyed.row.place)
                                }
                                .focused($focus, equals: .row(keyed.row.place))
                            }
                            if let empty = waiting.empty {
                                StudioEmptyLine(text: empty)
                            }
                            if let more = waiting.more {
                                StudioMoreButton(row: more, isFirst: false) { showMore(more) }
                            }
                        }
                    }
                    if room.boardPage != nil || room.zones != nil || room.plans != nil || room.audit != nil || room.files != nil {
                        StudioCard {
                            // The Board page, every column of the board with the console's
                            // filters (CC-31).
                            if let board = room.boardPage {
                                StudioLinkButton(
                                    row: board, icon: .task01, isFirst: true, isFocused: focus == .row(board.place),
                                    anchor: anchor(for: board.place)
                                ) {
                                    actions.open(board.place)
                                }
                                .focused($focus, equals: .row(board.place))
                            }
                            if let zones = room.zones {
                                StudioLinkButton(
                                    row: zones, icon: .shield01, isFirst: room.boardPage == nil, isFocused: focus == .row(zones.place),
                                    anchor: anchor(for: zones.place)
                                ) {
                                    actions.open(zones.place)
                                }
                                .focused($focus, equals: .row(zones.place))
                            }
                            if let plans = room.plans {
                                StudioLinkButton(
                                    row: plans, icon: .queue01, isFirst: room.boardPage == nil && room.zones == nil,
                                    isFocused: focus == .row(plans.place),
                                    anchor: anchor(for: plans.place)
                                ) {
                                    actions.open(plans.place)
                                }
                                .focused($focus, equals: .row(plans.place))
                            }
                            // CC-33: the audit trail and the files' history.
                            if let audit = room.audit {
                                StudioLinkButton(
                                    row: audit, icon: .note01, isFirst: room.boardPage == nil && room.zones == nil && room.plans == nil,
                                    isFocused: focus == .row(audit.place), anchor: anchor(for: audit.place)
                                ) {
                                    actions.open(audit.place)
                                }
                                .focused($focus, equals: .row(audit.place))
                            }
                            if let files = room.files {
                                StudioLinkButton(
                                    row: files, icon: .legalDocument01,
                                    isFirst: room.boardPage == nil && room.zones == nil && room.plans == nil && room.audit == nil,
                                    isFocused: focus == .row(files.place), anchor: anchor(for: files.place)
                                ) {
                                    actions.open(files.place)
                                }
                                .focused($focus, equals: .row(files.place))
                            }
                        }
                    }
                    // CC-57: this Mac's agent sessions in the board's checkouts.
                    StudioRoomSessions(room: room, actions: actions, focus: $focus, anchor: room.sessions.flatMap { anchor(for: $0.place) })
                    // The zones' owners and the board's settings (CC-34).
                    if room.owners != nil || room.settings != nil {
                        StudioCard {
                            if let owners = room.owners {
                                StudioLinkButton(
                                    row: owners, icon: .userGroup, isFirst: true, isFocused: focus == .row(owners.place),
                                    anchor: anchor(for: owners.place)
                                ) {
                                    actions.open(owners.place)
                                }
                                .focused($focus, equals: .row(owners.place))
                            }
                            if let settings = room.settings {
                                StudioLinkButton(
                                    row: settings, icon: .settings01, isFirst: room.owners == nil, isFocused: focus == .row(settings.place),
                                    anchor: anchor(for: settings.place)
                                ) {
                                    actions.open(settings.place)
                                }
                                .focused($focus, equals: .row(settings.place))
                            }
                        }
                    }
                    // CC-36: the board's GitHub page, and Export.
                    StudioRoomGithubExport(
                        room: room, actions: actions, focus: $focus, anchor: room.github.flatMap { anchor(for: $0.place) })
                }
                .padding(CCSpace.space6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Tab takes focus to rows below the fold: the room scrolls to show where it went.
            .ccScrollsToFocus()
        }
        .task(id: returnTo) {
            guard let returnTo, NSApplication.shared.isFullKeyboardAccessEnabled else { return }
            // CC-67: a question takes focus by its session's id.
            let wanted = returnQuestion.map { StudioFocus.question($0) } ?? .row(returnTo)
            await returnAnchor.settleFocus(on: wanted, get: { focus }, set: { focus = $0 })
        }
    }

    /// The board's name and its last read, and New task…, the form inside the app (CC-38),
    /// while something could send it.
    private var topBar: some View {
        HStack(spacing: CCSpace.space3) {
            Text(room.title)
                .ccTextStyle(.h4)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(room.title)
                .accessibilityAddTraits(.isHeader)
            Text(room.lastRead)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: CCSpace.space4)
            if let newTask = room.newTask {
                Button {
                    actions.perform(newTask.action)
                } label: {
                    HStack(spacing: CCSpace.space2) {
                        CCIconView(.plusSign).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                        Text(newTask.text)
                    }
                }
                .buttonStyle(.cc(.outline))
                .fixedSize()
                .keyboardShortcut("n")
                .accessibilityLabel(newTask.voiceOver)
            }
        }
        .padding(.horizontal, CCSpace.space6)
        .frame(height: CCStudioPage.topBarHeight)
    }
}

/// The room's one line about its state, toned, behind the alert circle the console's own
/// alerts carry in every tone, with its button when it has one. Its words keep to the
/// measure, so a wide window does not draw them as one long line.
struct StudioNotice: View {
    let notice: Notice
    let actions: StudioActions

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        let tone = notice.tone.color
        HStack(alignment: .center, spacing: CCSpace.space3) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                CCIconView(.alertCircle)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(tone)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                Text(notice.text)
                    .ccTextStyle(.body, color: tone)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            .accessibilityElement(children: .combine)
            Spacer(minLength: CCSpace.space3)
            if let button = notice.button {
                // Outlined, so the line's soft ground shows through. Busy while the core is
                // asked or reads: it keeps its look, with a spinner, and takes no second press.
                Button {
                    actions.perform(button.action)
                } label: {
                    HStack(spacing: CCSpace.space2) {
                        if button.isBusy {
                            ProgressView().controlSize(.small)
                        }
                        Text(button.label)
                    }
                }
                .buttonStyle(CCButtonStyle(.outline, isBusy: button.isBusy))
                .disabled(button.isBusy)
                .fixedSize()
                .accessibilityLabel(button.label)
            }
        }
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(notice.tone.soft, in: shape)
        .overlay { shape.strokeBorder(tone) }
        // On the tone's soft ground over the dark panel, primary measures under 3:1 (2.3 on
        // warning-soft, 2.6 on danger-soft): its button's focus outline is in primary-hover,
        // the purple fill the design system lifts for a dark surface, which measures 3:1 or
        // more on both grounds in both themes (pairs.json). Not primary-text, which is for
        // text: the purple is a fill.
        .ccFocusRingColor(.primaryHover)
    }
}

/// Triage, Todo, In Progress, In Review and Done, in one card: what the board holds, read
/// as one line.
struct StudioCounts: View {
    let counts: CountsRow

    var body: some View {
        StudioCard {
            HStack(spacing: 0) {
                    ForEach(Array(counts.counts.enumerated()), id: \.offset) { index, count in
                        VStack(alignment: .leading, spacing: CCSpace.space1) {
                            Text(count.value).ccTextStyle(.h3).monospacedDigit()
                            Text(count.label).ccTextStyle(.small, color: CCColor.textSecondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CCSpace.space4)
                        .padding(.vertical, CCSpace.space3)
                        .overlay(alignment: .leading) {
                            if index > 0 {
                                Rectangle().fill(CCColor.border).frame(width: 1)
                            }
                        }
                    }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(counts.voiceOver)
        }
    }
}

/// A part of the room: its title and how many, over a card of rows.
struct StudioSection<Content: View>: View {
    let title: String
    let count: String
    let content: Content

    init(title: String, count: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                Text(title).ccTextStyle(.h4)
                Text(count)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .monospacedDigit()
                    .padding(.horizontal, CCSpace.space2)
                    .background(CCColor.bgElev3, in: Capsule())
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            StudioCard { content }
        }
    }
}

/// A card of rows: a border, the card radius, and the rows' own dividers. Its rows lie
/// space-2 inside its edge, so that the focus outline of one, which reaches space-1 out of
/// it, lies inside the card, clear of its border: the card cuts what lies outside it. Their
/// corners, radius-md, are the card's less that room, so that they run parallel to it.
struct StudioCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(spacing: 0) { content }
            .padding(CCSpace.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .overlay { shape.strokeBorder(CCColor.border) }
    }
}

/// A task: its id and plan chip over its title, and its grant or its last update. Pressed,
/// its page opens.
struct StudioTaskButton: View {
    let row: TaskRow
    let isFirst: Bool
    /// The row has keyboard focus: the room binds it, to give it back after Back.
    let isFocused: Bool
    /// Where the row lies, for the room to give it focus as Back closes the page it opened.
    var anchor: StudioFocusAnchor? = nil
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space4) {
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    HStack(spacing: CCSpace.space2) {
                        Text(row.id).ccTextStyle(.small, color: CCColor.textSecondary).lineLimit(1)
                        if let plan = row.plan {
                            Text(plan)
                                .ccTextStyle(.small, color: CCColor.primaryText)
                                .lineLimit(1)
                                .padding(.horizontal, CCSpace.space2)
                                .background(CCColor.primarySoft, in: Capsule())
                        }
                        // CC-35: a task In Review's review signals, as the console flags its card.
                        ForEach(row.flags) { flag in
                            StudioChip(chip: flag)
                        }
                    }
                    Text(row.title)
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.detail)
                    .ccTextStyle(.small, color: row.detailTone == .warning ? CCColor.warning : CCColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, CCSpace.space4)
            .padding(.vertical, CCSpace.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioRowStyle())
        .background { if let anchor { StudioFocusAnchorView(anchor: anchor) } }
        .accessibilityLabel(row.voiceOver)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
    }
}

/// A row that opens a page: the requests, the zone map, the plans.
struct StudioLinkButton: View {
    let row: LinkRow
    let icon: CCIcon?
    let isFirst: Bool
    /// The row has keyboard focus: the room binds it, to give it back after Back.
    let isFocused: Bool
    /// Where the row lies, for the room to give it focus as Back closes the page it opened.
    var anchor: StudioFocusAnchor? = nil
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: CCSpace.space3) {
                if let icon {
                    CCIconView(icon)
                        .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                        .foregroundStyle(CCColor.textSecondary)
                }
                Text(row.text)
                    .ccTextStyle(.body, color: CCColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CCIconView(.arrowRight01)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.textTertiary)
            }
            .padding(.horizontal, CCSpace.space4)
            .padding(.vertical, CCSpace.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioRowStyle())
        .background { if let anchor { StudioFocusAnchorView(anchor: anchor) } }
        .accessibilityLabel(row.voiceOver)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
    }
}

/// The row a capped list ends with: 'Show 30 more', which lists more in place; once the
/// room lists all it can, only how many it leaves out.
struct StudioMoreButton: View {
    let row: MoreRow
    let isFirst: Bool
    let showMore: () -> Void

    var body: some View {
        if row.canShowMore {
            Button(action: showMore) {
                HStack(spacing: CCSpace.space3) {
                    Text(row.text)
                        .ccTextStyle(.body, color: CCColor.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CCIconView(.arrowDown01)
                        .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                        .foregroundStyle(CCColor.textTertiary)
                }
                .padding(.horizontal, CCSpace.space4)
                .padding(.vertical, CCSpace.space3)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioRowStyle())
            .accessibilityLabel(row.voiceOver)
            .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
            .ccFocusRing(cornerRadius: CCRadius.radiusMd)
        } else {
            StudioEmptyLine(text: row.text)
                .accessibilityLabel(row.voiceOver)
                .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        }
    }
}

/// What an empty list says, in a row of its own.
struct StudioEmptyLine: View {
    let text: String

    var body: some View {
        Text(text)
            .ccTextStyle(.body, color: CCColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CCSpace.space4)
            .padding(.vertical, CCSpace.space3)
    }
}

/// The rule between two rows of a card.
struct StudioDivider: View {
    let isShown: Bool

    var body: some View {
        if isShown {
            Rectangle().fill(CCColor.border).frame(height: 1)
        }
    }
}

/// A row of the room: bg-hover under the pointer and while pressed, on radius-md, inside its
/// card's room.
struct StudioRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioRowBody(configuration: configuration)
    }
}

private struct StudioRowBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background(
                isHovered || configuration.isPressed ? CCColor.bgHover : Color.clear,
                in: RoundedRectangle(cornerRadius: CCRadius.radiusMd)
            )
            .onHover { isHovered = $0 }
    }
}

/// A fact that opens a page, as a link: bg-hover under the pointer and while pressed, on
/// radius-sm, reaching a little round its words as the room's rows do round theirs.
struct StudioLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StudioLinkBody(configuration: configuration)
    }
}

private struct StudioLinkBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .padding(.horizontal, CCSpace.space1)
            .background(
                isHovered || configuration.isPressed ? CCColor.bgHover : Color.clear,
                in: RoundedRectangle(cornerRadius: CCRadius.radiusSm)
            )
            .onHover { isHovered = $0 }
            // Its words stay in their column: the fill reaches out round them.
            .padding(.horizontal, -CCSpace.space1)
    }
}

/// The window while no board is paired, as the design system's empty state draws a page
/// with nothing in it (components.css, `.empty`): a centred column, the inbox on a tinted
/// tile, which a lone glyph on a wide panel is not, the title, the hint under it, and Pair a
/// board…. The hint is in text-secondary, not the state's text-tertiary: it is the one
/// line that says what to do, and text-tertiary is for large text only.
struct StudioEmptyRoom: View {
    let empty: EmptyRoom
    let pair: () -> Void

    var body: some View {
        // components.css .empty: a 1 px dashed border on radius-xl, round a centred column.
        // Its bg-elev-1 is the panel's own here.
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        VStack(spacing: 0) {
            CCIconView(.inbox)
                .frame(width: CCStudioPage.emptyIcon, height: CCStudioPage.emptyIcon)
                .foregroundStyle(CCColor.primaryText)
                .frame(width: CCStudioPage.emptyMark, height: CCStudioPage.emptyMark)
                .background(CCColor.primarySoft, in: RoundedRectangle(cornerRadius: CCRadius.radiusLg))
                .padding(.bottom, CCSpace.space3)
                .accessibilityHidden(true)
            Text(empty.title)
                .ccTextStyle(.h4)
                .accessibilityAddTraits(.isHeader)
            Text(empty.text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CCSpace.space2)
            Button(empty.button, action: pair)
                .buttonStyle(.cc(.primary))
                .padding(.top, CCSpace.space4)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: CCStudioPage.emptyMeasure)
        .padding(.vertical, CCSpace.space10)
        .padding(.horizontal, CCSpace.space6)
        .frame(maxWidth: .infinity)
        .overlay { shape.strokeBorder(CCColor.border, style: CCStudioPage.emptyBorder) }
        .padding(CCSpace.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension CCStudioPage {
    /// The empty room's measure: a short column, so its lines stay short in a wide window.
    static let emptyMeasure: CGFloat = 480
    /// The empty state's tile, and the icon on it (components.css, `.empty__mark`).
    static let emptyMark: CGFloat = 44 // no-raw-values: components.css .empty__mark is 44px, no token
    static let emptyIcon: CGFloat = 21 // no-raw-values: components.css .empty__mark svg is 21px, no token
    /// The empty state's border: `1px dashed`, in the dashes a browser draws for it.
    static let emptyBorder = StrokeStyle(lineWidth: 1, dash: [3, 3]) // no-raw-values: components.css .empty 1px dashed border, no token

    /// The design system's measure for prose, `.measure { max-width: 78ch }`: 78 times the
    /// width of the body face's zero.
    @MainActor static var measure: CGFloat {
        let zero = NSAttributedString(string: "0", attributes: [.font: CCTextStyle.body.nsFont])
        return (zero.size().width * 78).rounded(.up)
    }
}

extension StudioTone {
    /// The tone's colour: its words, its icon and its border.
    var color: Color {
        switch self {
        case .info: CCColor.info
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        }
    }

    /// The tone's soft ground.
    var soft: Color {
        switch self {
        case .info: CCColor.infoSoft
        case .warning: CCColor.warningSoft
        case .danger: CCColor.dangerSoft
        }
    }
}
