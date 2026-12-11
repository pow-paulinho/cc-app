---
name: qa
description: >-
  Use when writing or judging tests, CI checks or verification evidence for CC
  for Mac: what the Linux and macOS jobs can prove, and what only a person at a
  Mac can see.
topic: qa
status: seeded
seeded_by: CC-10
sources: [CC-10]
updated: 2026-12-11
---

# QA playbook — CC for Mac

What this repository's tests and CI runners can prove, learned one close at a time.

## What an agent must know

- The macos-26 runner allows screencapture, System Events and a switch to dark mode, so a capture of the menu bar can come from CI rather than from the owner's Mac (app/scripts/smoke.sh) (CC-10)
