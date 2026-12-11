---
name: design
description: >-
  Use when drawing or reviewing anything the app shows: the generated tokens,
  fonts, shadows, motion and the screens built on them.
topic: design
status: seeded
seeded_by: CC-11
sources: [CC-11]
updated: 2026-12-11
---

# Design playbook — CC for Mac

What the native design system taught, learned one close at a time.

## What an agent must know

- Resolving a conflict in the app target by keeping both sides can leave a function without its closing brace, and only the App on macOS job compiles CCForMac, so every Linux check passes on the broken merge: read the resolved Swift, or wait for the macOS job, before merging (.github/workflows/ci.yml) (CC-11)
- A CSS shadow's blur is twice SwiftUI's blur radius: draw it as a Gaussian with sigma = blur / 2, which the drawing test compares with the CSS model (app/Sources/CCDesign/Shadow.swift) (CC-11)
