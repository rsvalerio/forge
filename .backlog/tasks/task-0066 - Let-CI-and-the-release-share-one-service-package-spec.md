---
id: TASK-0066
title: 'Let CI and the release share one service-package spec'
status: To Do
assignee: []
created_date: '2026-12-02 23:19'
labels:
  - deb
  - duplication
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `actions/deb-from-dist/action.yml`, `.github/workflows/publish-deb-dist.yml`, docs/consuming.md ("Service packages", "deb-service-smoke")

**What**: a service package's inputs (description, unit, conffiles with owner and mode, files, system user, state directory) are written twice in each consumer: once in its `publish-deb-dist` wrapper, for the release, and again in the CI job that builds the same package with `deb-from-dist` before `deb-service-smoke` tests it. valycheck now carries both copies (`publish-deb-dist.yml` and ci.yml's `deb` job), with a "change them in both places" comment. A change made in only one place means CI tests a package that the release does not ship.

**Decide**: one source for the spec. For example, a `spec` input on `deb-from-dist` and `publish-deb-dist` naming a file in the consumer's repo (say `packaging/deb/package.yml`) that holds every control and service-mode field, with the inline inputs still accepted and the spec file taking precedence or conflicts failing the step.

**Origin**: valycheck's migration to forge v0.8.0 (valycorp/valycheck#66, 2026-12-02).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A consumer declares its service package once, and both publish-deb-dist and a CI deb-from-dist step build from it
- [ ] #2 docs/consuming.md shows the release wrapper and the CI smoke job using the shared spec
- [ ] #3 A spec that names a missing file, or an inline input that conflicts with the spec, fails the step with a message
<!-- AC:END -->
