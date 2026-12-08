---
id: TASK-0069
title: 'Bump forge''s mise.toml ops pin from 0.90.1 to the current release and reconcile what the new ops reports'
status: To Do
assignee: []
created_date: '2026-12-08 19:05'
labels:
  - tooling
  - ci
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `mise.toml` (`ops = "0.90.1"`), `.ops.toml`, `.github/workflows/test-self.yml` (setup-tools installs ops at mise.toml's pin), `docs/consuming.md`

**What**: forge's own gates and test-self still run ops 0.90.1. The current release is v0.102.0 (2026-12-06). Since TASK-0068, docs/consuming.md describes v0.102.0 behaviour: `ops init --rust --release` scaffolds the dist config and runs `dist generate`, and `ops lint-actions` accepts `secrets: inherit` on a `$/` call. forge's gates have not been checked against that version. Bump the pin to the current ops release, run `ops verify` and `ops qa` under it, and reconcile whatever the new ops reports: new lint findings, changed builtins (`lint-actions`, `check-yaml`), and `.ops.toml` keys that were renamed or deprecated. Where forge's docs describe ops behaviour, check them against the new version too.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 mise.toml pins ops at the current release (v0.102.0 or later)
- [ ] #2 ops verify and ops qa pass under the new pin, locally and in test-self
- [ ] #3 Every finding or config change the new ops brings is fixed in forge or recorded with its reason
- [ ] #4 Where forge's docs describe ops behaviour (lint-actions on $/ calls, the release scaffold), they match the pinned version
<!-- AC:END -->
