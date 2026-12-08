---
id: TASK-0068
title: 'Retire the canonical release.yml template: consumers run plain dist generate, configured through dist-workspace.toml'
status: To Do
assignee: []
created_date: '2026-12-06 10:56'
labels:
  - release
  - docs
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
dedup_key: 'retire-canonical-release-yml'
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `templates/.github/workflows/release.yml`, `docs/consuming.md` ("release.yml for cargo-dist"), `.github/dependabot.yml`

**What**: ops TASK-2920 (rsvalerio/ops #193, released in ops v0.102.0) found that dist 0.34.0 can express almost every `# forge edit` as config: SHA pins through `[dist.github-action-commits]`, publish-job permissions through `[dist.github-custom-job-permissions]`, the toolchain step through `github-build-setup`. Edit 2 (RUSTC_WRAPPER) is unneeded when sccache is set only in mise.toml's [env]. Edit 6 goes away with `allow-dirty`. Two remain upstream: pipefail on the build-local "Install dist" step (a PR to axodotdev/cargo-dist) and `secrets: inherit` (dist issue #2282). ops then scaffolds the dist config and runs `dist generate`, and `dist plan` becomes the drift check, so forge's hand-maintained copy goes.

Also correct edit 5's premise in docs/consuming.md: dist's `uses: $/.github/workflows/x.yml` is GitHub's same-repository syntax (GitHub changelog 2026-07-30, dist #2456), not a bug.

Decided 2026-12-06: release.yml stays plain dist output; forge and ops plug in through dist's extension points and per-repo wrappers around forge's reusable workflows.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 templates/.github/workflows/release.yml is removed, or kept only as a pointer to the ops scaffold
- [ ] #2 docs/consuming.md describes the dist-config approach and the remaining upstream gaps with links
- [ ] #3 The note on dist's $/ syntax is corrected
- [ ] #4 Dependabot config and docs no longer expect consumers' release.yml to carry SHA pins Dependabot moves
<!-- AC:END -->
