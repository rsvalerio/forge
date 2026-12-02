---
id: TASK-0061
title: 'bump''s owner input defaults to rsvalerio, which breaks every repo another owner holds'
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
**File**: `.github/workflows/bump.yml` (and `publish-deb-dist.yml`'s App-token scoping)

**What**: `owner` defaults to `rsvalerio`, so a repo under valycorp has to pass `owner: ${{ github.repository_owner }}`. Without it, the App token is minted for `rsvalerio/<repo>`, and the resulting 404 reads like a credentials problem (dbsec's bump.yml explains this at length). valycheck had to copy the same line.

**Approach**: default to an empty value and fall back to `github.repository_owner`. For repos rsvalerio owns the result is the same, so callers on v1 see no change. Keep the apt repo's owner, `rsvalerio/apt`, separate from the caller's own owner.

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A caller outside rsvalerio needs no owner input to bump
- [ ] #2 rsvalerio callers behave as before
- [ ] #3 docs/consuming.md updated
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
bump branch worktree-agent-a6c58cd7714c58e35, commit 174258b (owner defaults to github.repository_owner; publish-deb-dist keeps rsvalerio for apt). Unverified in CI.
<!-- SECTION:NOTES:END -->
