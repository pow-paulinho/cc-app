---
name: release
description: What an agent must know before a release task here.
topic: release
status: seeded
sources: []
updated: 2026-12-27
---

## What an agent must know

- Under set -o pipefail, a pipe that ends in grep -q can return 141 when grep exits early and the writer dies of SIGPIPE; read the input to the end instead, as found() does (app/scripts/release/test.sh) (CC-53)
- A release's version has one source: core/package.json's version and the commit count, which make-app.sh writes into the plist; the template carries neither (app/scripts/version.sh) (CC-53)
