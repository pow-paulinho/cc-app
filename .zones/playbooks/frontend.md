---
name: frontend
description: >-
  Use when changing the app's windows or screens: how a window opens and comes
  forward, how CI draws every screen into pictures, and how tests send keys.
topic: frontend
status: seeded
seeded_by: CC-12
sources: [CC-12]
updated: 2026-12-12
---

# Frontend playbook — CC for Mac

What the app's windows and pictures taught, learned one close at a time.

## What an agent must know

- A live capture of a window is never exactly one colour: its rounded corners leave pixels a level or two off the canvas, so a flatness check without a tolerance passes a blank window (app/Sources/CCForMacUI/Catalog/Picture.swift) (CC-12)
- cacheDisplay leaves out the focus ring, always-shown scroll bars and SwiftUI's blur, and on a 1x display it magnifies SwiftUI's 1x text: take pictures as live screencapture -l captures on a 2x CGVirtualDisplay (app/Sources/RenderScreens/main.swift) (CC-12)
- On the macOS runner, activate() is refused while Finder is in front: a tool or test that needs the active app's key window falls back to activate(ignoringOtherApps:), and the app's own controller keeps activate() on macOS 14 and later (app/Sources/RenderScreens/main.swift) (CC-12)
- A Return handed straight to NSApp.sendEvent does not press the default button: post each key event on the app's queue and take it off with nextEvent before sendEvent (app/Tests/CCForMacUITests/Keys.swift) (CC-12)
- A Swift Testing process that opens windows can exit with status 0 partway through a run: CI requires each run's 'Test run with … passed' line, and atexit turns an exit during a window test into a failure (app/Tests/CCForMacUITests/WindowTests.swift) (CC-12)
- A step without an if: is skipped after a failure, while !cancelled() steps still run: keep every test step before the zip and its upload, or a build that fails them is published (.github/workflows/ci.yml) (CC-12)
- SwiftUI's LinearGradient mixes stops in OKLab on macOS 26, and CSS mixes them in premultiplied gamma sRGB: expand a token gradient's stops in sRGB before drawing it (app/Sources/CCTokens/Values.swift) (CC-12)
