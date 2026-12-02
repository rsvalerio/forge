---
id: TASK-0060
title: 'First bump commits a CHANGELOG.md without a trailing newline'
status: To Do
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-01 19:29'
labels:
  - ci
  - bump
dependencies: []
modified_files: []
priority: low
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `.github/workflows/bump.yml`

**What**: when CHANGELOG.md does not exist yet, cog creates it with no final newline. The signed bump commit lands that file on main, and the consumer's next `ops verify` fails in end-of-file-fixer on every PR until someone fixes it by hand. Later bumps prepend to the file and keep its end, so this happens only on the first bump.

**Approach**: before the signed commit, make sure the changelog ends with exactly one newline.

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A first bump in a repo with no CHANGELOG.md commits one that passes ops end-of-file-fixer --check
- [ ] #2 test-self covers it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
bump branch worktree-agent-a6c58cd7714c58e35, commit 46f3558 (EOF newline normalised on every .md the bump touched; commit amended, tag moved). Test fails without fix. Unverified in CI.
<!-- SECTION:NOTES:END -->
