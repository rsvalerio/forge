---
id: TASK-0058
title: 'bump reports a failed pre-bump hook as nothing to release and finishes green'
status: In Progress
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-03 15:45'
labels:
  - ci
  - bump
dependencies: []
modified_files: []
priority: high
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `.github/workflows/bump.yml` (step "Run cog bump --auto")

**What**: the step tells "nothing to release" from a failure only by whether HEAD moved. A pre-bump hook that fails (valycheck: `cargo set-version 0.1.0` died in `cargo metadata`) also leaves HEAD in place, so the job logs "no version bump produced (cog exit 1); nothing to release", stays green, closes any open bump-failure issue and dispatches nothing. The only trace is one log line.

**Why it matters**: a broken release path looks the same as a quiet day. Nobody noticed until the release never appeared.

**Approach**: decide whether there is something to release before bumping (for example `cog bump --auto --dry-run`, or cog's own "no commits to bump" message), then require the real bump to succeed.

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A failing pre-bump hook fails the job and opens or updates the bump-failure issue
- [x] #2 A run with no releasable commits still ends green with bumped=false
- [x] #3 test-self covers both: a fixture whose pre-bump hook exits 1, and one with nothing to release

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
bump branch worktree-agent-a6c58cd7714c58e35, commit 6016516 (new actions/cog-bump with dry-run first). Local ops verify/qa green; unverified in CI. Integrated on integrate/todo-batch.

Merged in #41 (1d570ce). Checked criteria passed in CI; unchecked ones are still open.

Open: #1 the failing hook fails the cog step (covered in ops qa), but the notify job opening the issue has not run on a real failing bump.

valycheck v0.2.2 (https://github.com/valycorp/valycheck/actions/runs/47140062624) bumped through the stricter bump with a passing hook; AC #1 (a failing pre-bump hook opens the bump-failure issue) still has not run on a real failing bump, so this stays open.

<!-- SECTION:NOTES:END -->
