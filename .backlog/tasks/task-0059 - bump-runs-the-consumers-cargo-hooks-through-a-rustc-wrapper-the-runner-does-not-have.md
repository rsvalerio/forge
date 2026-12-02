---
id: TASK-0059
title: 'bump runs the consumer''s cargo hooks through a rustc wrapper the runner does not have'
status: Done
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-02 21:48'
labels:
  - ci
  - bump
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `.github/workflows/bump.yml`

**What**: a consumer's `.cargo/config.toml` can set `build.rustc-wrapper = "sccache"` (valycheck does). cog's `cargo set-version` hook runs `cargo metadata`, which probes rustc through the wrapper. The bump runner installs no sccache, so the hook fails with "could not execute process `sccache …/rustc -vV`". valycheck works around it in cog.toml with `env RUSTC_WRAPPER= cargo set-version {{version}}`. Every repo that uses sccache would need the same line.

**Approach**: the bump job builds nothing, so it can export `RUSTC_WRAPPER=""` (an empty value turns cargo's wrapper off) for the cog step. Check publish-crates and any other forge workflow that runs cargo outside rust-ci.

Related: rsvalerio/ops TASK-2905 (sccache through mise [env]).

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 bump's cog step runs with RUSTC_WRAPPER empty, so a consumer's rustc-wrapper config cannot break it
- [x] #2 The other forge workflows that run cargo are checked and fixed or documented
- [x] #3 docs/consuming.md notes it, so consumers can drop their own workaround

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
bump branch worktree-agent-a6c58cd7714c58e35, commit d1145a2 (RUSTC_WRAPPER and RUSTC_WORKSPACE_WRAPPER emptied in cog-bump and publish-crates; consuming.md section). Unverified in CI.

Merged in #41 (1d570ce); every criterion passed in CI run 46972388179.

<!-- SECTION:NOTES:END -->
