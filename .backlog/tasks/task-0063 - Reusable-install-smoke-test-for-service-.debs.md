---
id: TASK-0063
title: 'Reusable install smoke test for service .debs'
status: Done
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-03 15:45'
labels:
  - ci
  - deb
  - test
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: new workflow or composite action

**What**: valycheck's CI `deb` job installs the built .deb on the runner, which runs systemd, and checks:
- the system user, the conffile modes and the state directory mode;
- `systemd-analyze verify`;
- that the unit is enabled but not started after install;
- that it starts, and a health URL answers;
- reload, then reinstall (as an upgrade), then purge, which must remove the state;
- the journal is printed on failure.

The same job fits any service package, and it caught three real packaging bugs before release.

**Reference**: valycorp/valycheck `.github/workflows/ci.yml`, job `deb`.

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A forge workflow or action runs the install, start, reload, upgrade and purge cycle for a given .deb with inputs for the unit name, health URL, expected paths and modes, and optional setup commands
- [x] #2 valycheck's deb job can call it and keep only its app-specific checks (the ping and TCP monitors)

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
branch worktree-agent-a2db41614b6e704bc, commit e4e26b3 (actions/deb-service-smoke). Full cycle passed locally in a Debian systemd container; test-self job unverified on Ubuntu runners. AC2: example for valycheck in consuming.md, needs a forge release.

Merged in #41 (1d570ce). Checked criteria passed in CI; unchecked ones are still open.

Open: #2 needs valycheck's deb job to call deb-service-smoke after the next v1 release.

valycheck's CI deb job (valycheck#66, #67) builds the package from its cargo build binary with deb-from-dist and runs deb-service-smoke, keeping only its sysctl, config and ping/TCP monitor checks in setup and checks; green on valycheck#67 and #69.

<!-- SECTION:NOTES:END -->
