---
id: TASK-0065
title: 'Share the hand edits every dist-generated release.yml needs'
status: Done
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-03 15:45'
labels:
  - ci
  - release
  - duplication
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: consumers' `.github/workflows/release.yml`, docs/consuming.md

**What**: ops and valycheck (`allow-dirty = ["ci"]`) re-apply the same edits to dist's output by hand:
- pin actions to SHAs;
- add a step that installs the workspace-pinned toolchain;
- set `RUSTC_WRAPPER: ""`, because dist runners have no sccache;
- fix custom publish jobs, where dist emits `uses: $/.github/...` and `secrets: inherit`, and give each one explicit secrets and permissions;
- add each custom publish job to announce's `needs`.

Also, dist's install step is `curl … | sh` without pipefail. On valycheck v0.1.0 a transient download error (HTTP 618) let that step pass, and the build failed later with `dist: command not found`.

**Decide**: either a reusable dist-release workflow (the nesting budget is tight: release.yml → local wrapper → forge publish already uses 3 of 4 levels), or one canonical, documented release.yml that ops checks for drift (see the ops task on release scaffolding). Either way, install dist so that a failed download fails the step, for example through the mise pin in foundation.md's "Pipeline tools" table.

Pairs with rsvalerio/ops TASK-2903 (release scaffolding) and TASK-2904 (release check).

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The decision is recorded in docs, with the nesting-level analysis
- [x] #2 The list of required edits lives in one place that consumers follow or call, not copied in each repo
- [x] #3 A failed dist download fails the install step

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Proven by valycheck v0.2.2 (https://github.com/valycorp/valycheck/actions/runs/47140062624), its first release on forge v0.9.0, 2026-12-03: the decision and nesting analysis are in docs/consuming.md ("release.yml for cargo-dist"), the one list of edits is the canonical templates/.github/workflows/release.yml with its `# forge edit N` markers, and edit 4 runs the dist install under set -euo pipefail. valycheck's release.yml is that template minus the homebrew job (valycheck#66), and released v0.2.2 through it.
<!-- SECTION:NOTES:END -->
