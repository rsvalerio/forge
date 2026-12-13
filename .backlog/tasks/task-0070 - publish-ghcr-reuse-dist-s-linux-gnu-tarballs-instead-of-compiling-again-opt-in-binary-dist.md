---
id: TASK-0070
title: 'publish-ghcr: reuse dist''s linux-gnu tarballs instead of compiling again (opt-in `binary: dist`)'
status: Done
assignee: []
created_date: '2026-12-13 12:00'
updated_date: '2026-12-13 12:40'
labels:
  - ci
  - release
dependencies: []
modified_files:
  - .github/workflows/publish-ghcr.yml
  - .github/workflows/test-self.yml
  - ci/fixtures/publish-ghcr/Dockerfile.dist
  - docs/consuming.md
  - README.md
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `.github/workflows/publish-ghcr.yml`, `docs/consuming.md` ("publish-ghcr")

**What**: publish-ghcr builds the caller's Dockerfile from source on each arch, so every release compiles the Rust binary a second time after dist's build-local-artifacts already built the linux-gnu tarballs. publish-deb-dist already reuses those tarballs. Add an opt-in input `binary` (`source`, the default and today's behaviour, or `dist`; anything else fails the plan job). With `dist`, each per-platform build job downloads the run's `artifacts-*`, picks the tarball for its platform from the plan, stages its executables flat with mode 0755 into `<context>/dist-bin/` and builds with the build-arg `BINARY=dist`. Outside a dist release run it fails rather than build from source. Dist builds get their own layer cache scope. The input and build-arg names are agreed with the ops side, whose scaffold writes the consumer Dockerfile.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `binary` input, default `source`; any value but `source` or `dist` fails the plan job with a `publish-ghcr:` error
- [x] #2 With `dist`, the tarball per platform comes from the plan (none or more than one fails), is checked against its .sha256, and its executables land flat in `<context>/dist-bin/` with mode 0755
- [x] #3 The build gets `BINARY=dist` after the caller's `build-args`, and a dist build never shares a cache scope with a source build
- [x] #4 No `artifacts-*` in the run fails the build job clearly
- [x] #5 docs/consuming.md documents the input, the dist-bin/ and BINARY contract, the Dockerfile shape and the .dockerignore caveat
- [x] #6 test-self runs `binary: dist` under dry-run against fixture artifacts
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-13: tarball selection is in the plan job, so a missing target fails before any runner starts: among the chosen release's `artifacts`, the one whose entry in the plan's top-level `artifacts` map has kind `executable-zip` and lists the platform's triple (linux/amd64 -> x86_64-unknown-linux-gnu, linux/arm64 -> aarch64-unknown-linux-gnu). The executables are that entry's assets of kind `executable`, by `path` under the archive's top directory; paths that are absolute, contain `..` or collide once flattened fail the plan job. The archive must be .tar.gz, .tar.xz or .tar.zst. The build job verifies the `checksum` sidecar the plan names, refuses symlinks (as deb-from-dist does) and refuses a `dist-bin/` already in the checkout. The tarball, checksum and executables travel in the build matrix. The logic is inline: publish-ghcr loads no forge actions and has no `forge-ref`, and the nesting depth is unchanged.

Source builds keep their cache scope (`publish-ghcr-<key>-<arch>`), so existing caches stay valid; dist builds use `publish-ghcr-<key>-<arch>-dist`.

Checked locally: the plan step against a fixture plan and ops v0.65.0's dist-manifest.json, and its failure paths (bad `binary`, missing target, duplicate archive, no executables, nested paths); the staging step's success and failure paths; ci/fixtures/publish-ghcr/Dockerfile.dist builds with `BINARY=dist` and a staged dist-bin/, and fails without the build-arg. `ops verify` passes under ops 0.103.0; `ops qa` passes (the three Linux-only tests in a Debian trixie container).

Not testable in test-self: the failure paths, because a reusable-workflow call that fails marks the run failed and `uses:` jobs take no `continue-on-error`. Whether download-artifact fails or downloads nothing when no `artifacts-*` exists is unverified; either way the job fails, with the staging step's message in the second case. The new test-self jobs have not run on GitHub yet.
<!-- SECTION:NOTES:END -->
