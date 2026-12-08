---
id: TASK-0069
title: 'Bump forge''s mise.toml ops pin from 0.90.1 to the current release and reconcile what the new ops reports'
status: Done
assignee: []
created_date: '2026-12-08 19:05'
updated_date: '2026-12-08 21:20'
labels:
  - tooling
  - ci
dependencies: []
modified_files:
  - mise.toml
  - ci/fixtures/rust-ci/ops/mise.toml
  - ci/fixtures/rust-ci/private-https/mise.toml
  - ci/fixtures/rust-ci/private-ssh/mise.toml
  - docs/foundation.md
  - docs/consuming.md
  - actions/deb-from-dist/deb-from-dist.test.sh
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**File**: `mise.toml` (`ops = "0.90.1"`), `.ops.toml`, `.github/workflows/test-self.yml` (setup-tools installs ops at mise.toml's pin), `docs/consuming.md`

**What**: forge's own gates and test-self still run ops 0.90.1. The current release is v0.102.0 (2026-12-06). Since TASK-0068, docs/consuming.md describes v0.102.0 behaviour: `ops init --rust --release` scaffolds the dist config and runs `dist generate`, and `ops lint-actions` accepts `secrets: inherit` on a `$/` call. forge's gates have not been checked against that version. Bump the pin to the current ops release, run `ops verify` and `ops qa` under it, and reconcile whatever the new ops reports: new lint findings, changed builtins (`lint-actions`, `check-yaml`), and `.ops.toml` keys that were renamed or deprecated. Where forge's docs describe ops behaviour, check them against the new version too.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 mise.toml pins ops at the current release (v0.102.0 or later)
- [x] #2 ops verify and ops qa pass under the new pin, locally and in test-self
- [x] #3 Every finding or config change the new ops brings is fixed in forge or recorded with its reason
- [x] #4 Where forge's docs describe ops behaviour (lint-actions on $/ calls, the release scaffold), they match the pinned version
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-08: pinned ops 0.103.0 (released 2026-12-08, the latest) in mise.toml, the three rust-ci fixtures' mise.toml and docs/foundation.md's tool table.

Under 0.103.0, installed through actions/setup-ops: forge's `ops verify` passes with no new findings and no warnings about `.ops.toml` keys; `lint-actions` and `check-yaml` report nothing. The rust-ci fixture (`ci/fixtures/rust-ci/ops`) passes `ops verify` and `ops qa`. forge's `ops qa` passes move-major-tag, setup-tools and cog-bump on macOS; the other three need Linux (dpkg-deb, readelf, GNU stat) and were run in a Debian trixie container: pool-update and private-git-deps pass. deb-from-dist failed there with "dpkg-deb: tar subprocess was killed by signal (Broken pipe)": `contents | grep -q` under pipefail, where grep's early exit kills dpkg-deb. Not an ops change, but a race the gate can lose anywhere; the test now captures the listing before grepping (3/3 passes after).

Docs checked against 0.103.0: `ops lint-actions` rejects `secrets: inherit` on a `./` call and accepts it on a `$/` call, as consuming.md says. `ops init --rust --release` writes dist-workspace.toml, dist-build-setup.yml and the bump and publish-deb-dist wrappers, then runs `dist generate`, as consuming.md says; it now also writes the `publish-homebrew` permissions entry, so consuming.md's publish-homebrew section no longer says it does not (it still adds neither the `publish-jobs` entry nor the wrapper). New in 0.103.0 and not described by forge: the scaffold pins cargo-dist in mise.toml, and the publish-ghcr wrapper moved to `--service`; forge's docs do not claim otherwise.

test-self on PR #51 (run 48164286878) passed every check under 0.103.0, `ops verify`, `ops qa` and the rust-ci fixture jobs included.
<!-- SECTION:NOTES:END -->
