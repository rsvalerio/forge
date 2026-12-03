---
id: TASK-0062
title: 'Service-package mode for deb-from-dist and publish-deb-dist'
status: Done
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-03 15:45'
labels:
  - ci
  - deb
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `actions/deb-from-dist/`, `.github/workflows/publish-deb-dist.yml`

**What**: deb-from-dist packages only the binary plus LICENSE and README. A daemon needs more: a systemd unit, a static system user, a state directory, conffiles under /etc (with group-readable modes when they hold secrets), and maintainer scripts. Those scripts create the user, daemon-reload, enable without starting, try-restart on upgrade, stop and disable on remove, and delete state on purge. valycheck could not use publish-deb-dist, so it carries its own `publish-deb.yml` and `packaging/deb/build.sh`. oxydraw has another hand-written version.

valycheck also computes `Depends: libc6 (>= <newest GLIBC_ symbol>)` with readelf, instead of a hand-maintained value. That is worth having in every mode.

**Reference**: valycorp/valycheck `packaging/deb/` (build.sh, postinst, prerm, postrm, conffiles, valycheck.service, valycheck.env, valycheck.toml).

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 deb-from-dist accepts a unit file, /etc files marked as conffiles with owner, group and mode, a system user and a state dir, and generates the maintainer scripts
- [x] #2 Optional custom maintainer-script fragments are supported
- [x] #3 libc6 Depends is derived from the binary's GLIBC_ symbols
- [x] #4 valycheck can drop publish-deb.yml and build.sh and keep only its unit and config files

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
branch worktree-agent-a929f051c0329a285, commits 2a1b894, 13801d6. AC1-3 implemented with local test-deb-from-dist; AC4 documented migration for valycheck (not applied). libc-depends defaults true (changes existing control files). Unverified in CI.

Merged in #41 (1d570ce). Checked criteria passed in CI; unchecked ones are still open.

Open: #4 needs valycheck to migrate to the service mode after the next v1 release.

Proven by valycheck v0.2.2 (https://github.com/valycorp/valycheck/actions/runs/47140062624), its first release on forge v0.9.0, 2026-12-03: valycheck#66 deleted publish-deb.yml, build.sh, control.in, conffiles and the maintainer scripts (only the unit and the two /etc files remain), and valycheck#67 moved the fields to packaging/deb/package.yml as deb-from-dist's spec. custom-publish-deb-dist built amd64 and arm64 from it and committed both to rsvalerio/apt (f0f8d75); the amd64 control, conffiles and generated postinst match what valycheck shipped before.

<!-- SECTION:NOTES:END -->
