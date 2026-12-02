---
id: TASK-0067
title: 'deb-from-dist: package a locally built binary, not only dist tarballs'
status: To Do
assignee: []
created_date: '2026-12-02 23:19'
labels:
  - deb
  - ci
dependencies: []
modified_files: []
priority: low
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `actions/deb-from-dist/action.yml`, `actions/deb-from-dist/deb-from-dist.sh`, docs/consuming.md ("deb-service-smoke")

**What**: `deb-from-dist` takes its binary only from cargo-dist tarballs (`artifacts-dir` or `tag`), each checked against a `.sha256` sidecar. A consumer's CI, which builds with `cargo build` and has no dist run, has to fake a dist archive first: `<app>-<triple>/` holding the binary, README.md and LICENSE, tarred, with a sha256 file. valycheck's ci.yml `deb` job does exactly that, so that it can test with `deb-service-smoke` the package it releases. That glue is in every consumer and depends on dist's archive layout.

**Fix**: a `binary` input (with `target` or `arch`, and optional doc paths) as a third source next to `artifacts-dir` and `tag`. It stages the given binary directly; the checksum step does not apply. consuming.md's deb-service-smoke example then shows the whole CI job.

**Origin**: valycheck's migration to forge v0.8.0 (valycorp/valycheck#66, 2026-12-02).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 deb-from-dist accepts a binary path and its architecture as a third source, exclusive with artifacts-dir and tag
- [ ] #2 docs/consuming.md's deb-service-smoke example builds the .deb from cargo build output with no hand-made tarball
- [ ] #3 deb-from-dist.test.sh covers the binary source, including an unsupported architecture
<!-- AC:END -->
