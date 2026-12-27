import CCStudioModel
import Foundation
import Testing

/// Where the focus outline shows (CC-76, criterion 1): once a key moves focus, Tab, Shift-Tab or
/// an arrow; not after a click, but round a text being edited; and nowhere as a window opens,
/// until a key moves focus. Typing in a field keeps a field's outline, and a shortcut with ⌘
/// changes nothing, nor does any other key.
@Suite struct FocusVisibilityTests {
    typealias Key = FocusVisibility.Key

    // Virtual key codes, as AppKit gives them.
    static let tab: UInt16 = 48
    static let left: UInt16 = 123
    static let right: UInt16 = 124
    static let down: UInt16 = 125
    static let up: UInt16 = 126
    static let arrows = [left, right, down, up]
    static let returnKey: UInt16 = 36
    static let enter: UInt16 = 76
    static let space: UInt16 = 49
    static let escape: UInt16 = 53
    static let delete: UInt16 = 51
    static let pageDown: UInt16 = 121
    /// c, t, k, w and [: a letter typed, the Terminal world's c and t, and the window's ⌘K, ⌘W and ⌘[.
    static let letters: [UInt16] = [8, 17, 40, 13, 33]
    /// Where the outline can be as a key goes down: as the app starts, after a key that moved
    /// focus, after a click, and as a window opens.
    static let starts: [[FocusVisibility.Input]] = [
        [], [.key(Key(code: tab))], [.pointerDown], [.windowOpened], [.keyboardWalk],
    ]

    /// The model after `inputs`, from the app's start.
    func visibility(after inputs: [FocusVisibility.Input]) -> FocusVisibility {
        var visibility = FocusVisibility()
        for input in inputs {
            visibility.hear(input)
        }
        return visibility
    }

    func key(_ code: UInt16, _ modifiers: FocusVisibility.Modifiers = [], in receiver: FocusVisibility.Receiver = .control)
        -> FocusVisibility.Input
    {
        .key(Key(code: code, modifiers: modifiers, receiver: receiver))
    }

    /// The outline shows round a control and round a text being edited, each with focus, as
    /// `control` and `text` say; round nothing without focus.
    func expectShows(
        _ visibility: FocusVisibility, control: Bool, text: Bool, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(visibility.showsOutline(hasFocus: true, isTextBeingEdited: false) == control, comment, sourceLocation: sourceLocation)
        #expect(visibility.showsOutline(hasFocus: true, isTextBeingEdited: true) == text, comment, sourceLocation: sourceLocation)
        #expect(!visibility.showsOutline(hasFocus: false, isTextBeingEdited: false), comment, sourceLocation: sourceLocation)
        #expect(!visibility.showsOutline(hasFocus: false, isTextBeingEdited: true), comment, sourceLocation: sourceLocation)
    }

    // MARK: - A window that opens

    @Test func theAppStartsWithNoOutline() {
        let start = FocusVisibility()
        #expect(start.outline == .nowhere)
        // Not round the field a window gives focus to as it opens either.
        expectShows(start, control: false, text: false)
    }

    @Test func aWindowThatOpensShowsNoOutlineWhereverTheLastKeyOrClickLeftIt() {
        for before in Self.starts {
            let opened = visibility(after: before + [.windowOpened])
            #expect(opened.outline == .nowhere, "after \(before)")
            expectShows(opened, control: false, text: false, "after \(before)")
        }
    }

    // MARK: - The keys that move focus

    @Test func tabAndShiftTabShowItRoundWhateverHasFocus() {
        for modifiers: FocusVisibility.Modifiers in [[], .shift, .control, [.shift, .control]] {
            // From a control, and out of a field, where Tab moves focus on as it does from a control.
            for receiver: FocusVisibility.Receiver in [.control, .text] {
                let shown = visibility(after: [.windowOpened, key(Self.tab, modifiers, in: receiver)])
                #expect(shown.outline == .everyControl, "Tab with \(modifiers) from \(receiver)")
                expectShows(shown, control: true, text: true, "Tab with \(modifiers) from \(receiver)")
            }
        }
    }

    @Test func anArrowAListAGridOrAWorldTakesShowsIt() {
        for arrow in Self.arrows {
            for modifiers: FocusVisibility.Modifiers in [[], .shift, .option] {
                let shown = visibility(after: [.windowOpened, key(arrow, modifiers)])
                #expect(shown.outline == .everyControl, "arrow \(arrow) with \(modifiers)")
                expectShows(shown, control: true, text: true)
            }
        }
    }

    @Test func anArrowInATextMovesItsCaretAndNoFocus() {
        for arrow in Self.arrows {
            #expect(visibility(after: [.windowOpened, key(arrow, in: .text)]).outline == .nowhere)
            #expect(visibility(after: [.pointerDown, key(arrow, in: .text)]).outline == .textBeingEdited)
            #expect(visibility(after: [key(Self.tab), key(arrow, in: .text)]).outline == .everyControl)
        }
    }

    @Test func optionTabIsTypedInAFieldAndMovesNoFocus() {
        #expect(visibility(after: [.windowOpened, key(Self.tab, .option, in: .text)]).outline == .nowhere)
        #expect(visibility(after: [.pointerDown, key(Self.tab, .option, in: .text)]).outline == .textBeingEdited)
    }

    // MARK: - A click

    @Test func aClickHidesItAndTheNextKeyThatMovesFocusBringsItBack() {
        var visibility = visibility(after: [.windowOpened, key(Self.tab)])
        expectShows(visibility, control: true, text: true)
        visibility.hear(.pointerDown)
        #expect(visibility.outline == .textBeingEdited)
        // Round no button, row or world's control: only round a field the person is editing.
        expectShows(visibility, control: false, text: true)
        visibility.hear(key(Self.tab, .shift))
        expectShows(visibility, control: true, text: true, "Shift-Tab")
        visibility.hear(.pointerDown)
        visibility.hear(key(Self.down))
        expectShows(visibility, control: true, text: true, "the down arrow")
        visibility.hear(.pointerDown)
        visibility.hear(key(Self.tab))
        expectShows(visibility, control: true, text: true, "Tab")
    }

    @Test func aFieldAClickPutTheCaretInShowsItsOutlineEvenInAWindowThatJustOpened() {
        let clicked = visibility(after: [.windowOpened, .pointerDown])
        expectShows(clicked, control: false, text: true)
    }

    @Test func everyMouseButtonIsAClick() {
        // The app hands the model the left, the right and any other button going down alike.
        let afterKey = visibility(after: [key(Self.tab), .pointerDown])
        let afterOpening = visibility(after: [.windowOpened, .pointerDown])
        #expect(afterKey == afterOpening)
        #expect(afterKey.outline == .textBeingEdited)
    }

    // MARK: - Typing, shortcuts and the other keys

    @Test func typingInAFieldKeepsAFieldsOutline() {
        let typed = [Self.letters, [Self.space, Self.delete, Self.returnKey, Self.enter]].flatMap { $0 }
        // Reached with Tab: the outline stays round the field, and round any control after it.
        var tabbed = visibility(after: [.windowOpened, key(Self.tab)])
        for code in typed {
            tabbed.hear(key(code, in: .text))
            tabbed.hear(key(code, .shift, in: .text))
        }
        #expect(tabbed.outline == .everyControl)
        // Clicked into: the field keeps its outline.
        var clicked = visibility(after: [.windowOpened, .pointerDown])
        for code in typed {
            clicked.hear(key(code, in: .text))
        }
        expectShows(clicked, control: false, text: true)
        // The field a window gave focus to as it opened shows none while it is typed in: no key
        // moved focus to it.
        var opened = visibility(after: [.windowOpened])
        for code in typed {
            opened.hear(key(code, in: .text))
        }
        expectShows(opened, control: false, text: false)
    }

    @Test func aShortcutWithCommandChangesNothing() {
        let shortcuts = Self.letters + Self.arrows + [Self.tab, Self.returnKey, Self.space]
        for before in Self.starts {
            let start = visibility(after: before)
            for code in shortcuts {
                for modifiers: FocusVisibility.Modifiers in [.command, [.command, .shift], [.command, .option], [.command, .control]] {
                    for receiver in FocusVisibility.Receiver.allCases {
                        var after = start
                        after.hear(key(code, modifiers, in: receiver))
                        #expect(after == start, "key \(code) with \(modifiers) in \(receiver), after \(before)")
                    }
                }
            }
        }
    }

    /// Return, Enter and Space press the control that has focus, Escape goes back or closes, a
    /// letter is typed or is the Terminal world's shortcut on a line, Delete and Page Down move
    /// no focus: none of them shows the outline, nor hides it.
    @Test func theKeysThatMoveNoFocusChangeNothing() {
        let still = Self.letters + [Self.returnKey, Self.enter, Self.space, Self.escape, Self.delete, Self.pageDown]
        for before in Self.starts {
            let start = visibility(after: before)
            for code in still {
                for modifiers: FocusVisibility.Modifiers in [[], .shift, .option, .control] {
                    for receiver in FocusVisibility.Receiver.allCases {
                        var after = start
                        after.hear(key(code, modifiers, in: receiver))
                        #expect(after == start, "key \(code) with \(modifiers) in \(receiver), after \(before)")
                    }
                }
            }
        }
    }

    @Test func theKeysASessionsTerminalOrTheIslandTakesForTheirOwnChangeNothing() {
        for before in Self.starts {
            let start = visibility(after: before)
            for code in Self.arrows + [Self.tab] {
                for modifiers: FocusVisibility.Modifiers in [[], .shift] {
                    var after = start
                    after.hear(key(code, modifiers, in: .ownKeys))
                    #expect(after == start, "key \(code) with \(modifiers), after \(before)")
                }
            }
        }
    }

    @Test func onlyTabAndTheArrowsMoveFocus() {
        for code in UInt16(0)...UInt16(127) {
            let moves = Key(code: code).movesFocus
            #expect(moves == (code == Self.tab || Self.arrows.contains(code)), "key \(code)")
        }
    }

    // MARK: - The catalog

    @Test func theCatalogsFocusWalksAreTheKeyboardFromTheFirstStop() {
        let walk = visibility(after: [.windowOpened, .keyboardWalk])
        #expect(walk.outline == .everyControl)
        expectShows(walk, control: true, text: true)
    }
}
