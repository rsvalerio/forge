---
id: TASK-0056
title: 'Private git dependencies in the other workflows that run cargo'
status: In Progress
assignee: []
created_date: '2026-10-25 16:13'
updated_date: '2026-12-08 21:25'
labels:
  - ci
dependencies:
  - TASK-0055
priority: medium
ordinal: 2000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `.github/workflows/bump.yml`, `.github/workflows/publish-deb.yml`, `docs/consuming.md`

**What**: once TASK-0055 gives rust-ci a way to fetch private git dependencies, the other reusable workflows that make cargo resolve the workspace still cannot. `bump.yml` runs `cargo set-version`, which loads the workspace metadata and fetches git dependencies that are not yet in the local cache. `publish-deb.yml` runs the consumer's `build-command`, which compiles. A private-dependency repository that passes CI would still fail to bump or package.

Out of scope: `publish-homebrew.yml` and `publish-deb-dist.yml` repackage cargo-dist artifacts and do not compile. `publish-crates.yml`: crates.io rejects git dependencies without a registry version, so a crate with a private git dependency cannot be published there. Say that in the docs rather than wiring the action in.

**Why it matters**: private repositories should get the whole forge pipeline, not only its CI half.

**Origin**: split from TASK-0055, 2026-10-25.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 bump.yml and publish-deb.yml accept the same private-dependency input and secret as rust-ci.yml and run the TASK-0055 action before any cargo step
- [ ] #2 A bump of a workspace with a private git dependency succeeds
- [x] #3 docs/consuming.md covers the input for both workflows and states why publish-homebrew, publish-deb-dist and publish-crates do not take it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Landed in #42 (c939f04) without the task being updated; checked 2026-12-08 against main (afb7b60).

#1: bump.yml and publish-deb.yml take `private-git-deps`, `app-client-id`, `forge-ref` and `GH_APP_PRIVATE_KEY` as rust-ci does, run actions/private-git-deps before any cargo step (bump: before Rust and the tools are installed; publish-deb: before `build-command`), and run `private-git-deps.sh clear` before writing to GitHub with their own token.

#3: docs/consuming.md, "Private git dependencies" → "In the other workflows", covers the input for both and says why publish-homebrew and publish-deb-dist (repackage dist's archives, never run cargo) and publish-crates (crates.io rejects a git dependency without a registry version) do not take it.

#2: test-self's `bump-private-deps` job runs bump.yml's steps in its order on a throwaway repository built from the private-https fixture, with `cargo set-version` as the cog hook, and passed on main (run 48141656976), as did `publish-deb dry run with a private git dependency`. bump.yml itself cannot run in test-self (it pushes), so this stays open until a consumer with a private git dependency bumps through it.
<!-- SECTION:NOTES:END -->
