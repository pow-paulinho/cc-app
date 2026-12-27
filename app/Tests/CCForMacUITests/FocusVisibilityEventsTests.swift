import AppKit
import CCDesign
@testable import CCForMacUI
import CCStudioModel
import Testing

/// The app's focus visibility (CC-76): what each of AppKit's events is to the model, what has
/// the keyboard as a key goes down, and where the outline shows for what the model decides.
/// It hears no event here, and changes nothing the app's outline shows.
@MainActor @Suite struct FocusVisibilityEventsTests {
    func key(_ code: UInt16, _ characters: String, holding flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown)
        throws -> NSEvent
    {
        try #require(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func mouse(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1)
    }

    @Test func aKeyGoingDownIsItsCodeAndTheKeysHeld() throws {
        // In no window: a control, or nothing, has the keyboard.
        let tab = try key(48, "\t")
        #expect(CCFocusVisibility.input(tab) == .key(FocusVisibility.Key(code: 48)))
        let shiftTab = try key(48, "\t", holding: .shift)
        #expect(CCFocusVisibility.input(shiftTab) == .key(FocusVisibility.Key(code: 48, modifiers: .shift)))
        // Caps Lock, the numeric pad's flag and the function key's are no keys held.
        let shortcut = try key(40, "k", holding: [.command, .capsLock])
        #expect(CCFocusVisibility.input(shortcut) == .key(FocusVisibility.Key(code: 40, modifiers: .command)))
        let arrow = try key(125, "\u{F701}", holding: [.option, .control, .numericPad, .function])
        #expect(CCFocusVisibility.input(arrow) == .key(FocusVisibility.Key(code: 125, modifiers: [.option, .control])))
        // A key going up is nothing to the model.
        let up = try key(48, "\t", type: .keyUp)
        #expect(CCFocusVisibility.input(up) == nil)
    }

    @Test func aMouseButtonGoingDownIsAClick() throws {
        let left = try #require(mouse(.leftMouseDown))
        #expect(CCFocusVisibility.input(left) == .pointerDown)
        let right = try #require(mouse(.rightMouseDown))
        #expect(CCFocusVisibility.input(right) == .pointerDown)
        if let other = mouse(.otherMouseDown) {
            #expect(CCFocusVisibility.input(other) == .pointerDown)
        }
        // A button coming up is nothing to the model.
        let up = try #require(mouse(.leftMouseUp))
        #expect(CCFocusVisibility.input(up) == nil)
    }

    @Test func aPanelThatNeverMakesCCActiveTakesItsKeysForItsOwn() {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        #expect(CCFocusVisibility.receiver(in: window) == .control)
        #expect(CCFocusVisibility.receiver(in: nil) == .control)
        // As the Island's panel is made.
        let island = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        #expect(CCFocusVisibility.receiver(in: island) == .ownKeys)
    }

    @Test func theOutlineShowsWhereTheModelSays() {
        #expect(CCFocusVisibility.showing(FocusVisibility(outline: .everyControl)) == .everywhere)
        #expect(
            CCFocusVisibility.showing(FocusVisibility(outline: .textBeingEdited))
                == CCFocusRing.Showing(roundControls: false, roundText: true))
        #expect(CCFocusVisibility.showing(FocusVisibility(outline: .nowhere)) == .nowhere)
        // As the app starts, nowhere.
        #expect(CCFocusVisibility.showing(FocusVisibility()) == .nowhere)
    }
}
