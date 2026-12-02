---
id: TASK-0064
title: 'publish-ghcr: a dist custom publish job for multi-arch container images'
status: Done
assignee: []
created_date: '2026-12-01 19:00'
updated_date: '2026-12-02 21:48'
labels:
  - ci
  - release
dependencies: []
modified_files: []
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: new `.github/workflows/publish-ghcr.yml`

**What**: valycheck builds its image with a local dist publish job:
- one job per arch on a native runner (ubuntu-24.04 and ubuntu-24.04-arm);
- each pushes by digest;
- a manifest job joins the digests with `docker buildx imagetools create` into `:<version>` and `:latest`;
- the image gets the `org.opencontainers.image.source` label;
- the job has only `packages: write` permission and needs no secrets.

It belongs next to publish-deb-dist and publish-homebrew. It takes the dist `plan`, the image name, the Dockerfile and context, and the platforms.

Document the first-publish step too. GHCR creates a new package as private, so anonymous pulls fail until the owner changes its visibility in the UI. There is no REST endpoint for that.

**Reference**: valycorp/valycheck `.github/workflows/publish-ghcr.yml`.

**Origin**: valycheck's first release, 2026-12-01 (valycorp/valycheck #56, #57, #58).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 publish-ghcr.yml takes the dist plan and publishes a multi-arch image tagged with the version, and with latest except on prereleases
- [x] #2 Exercised in test-self or forge-testbed without touching a production image
- [x] #3 docs/consuming.md covers the setup, the publish-jobs line, the announce needs, and the visibility step

<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
branch worktree-agent-a7b01eeb63694e7e0, commit 1e21596 (publish-ghcr.yml, dry-run test-self jobs). Unverified in CI: buildx digest with push=false.

Merged in #41 (1d570ce); every criterion passed in CI run 46972388179.

<!-- SECTION:NOTES:END -->
