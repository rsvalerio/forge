---
id: TASK-0072
title: 'rust-ci: let a caller split the qa gate into parallel jobs'
status: Triage
assignee: []
created_date: '2027-01-02 12:54'
labels:
  - ci
  - performance
dependencies: []
modified_files:
  - .github/workflows/rust-ci.yml
  - .github/workflows/test-self.yml
  - docs/consuming.md
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
**What**: an optional rust-ci input that runs a caller's `ops qa` legs in several parallel jobs instead of one. Unset, it stays one `qa` job running `ops qa`.

**Why**: in valycorp/event0, `ops qa` decides how long CI takes: 7m47 in a job of 8m35, while `verify` finishes in 2m09 beside it (2 vCPU runner, 2027-01-02, event0 PR #93). Its legs run one after another: `test` 4m27, `test-ignored` 1m37, about 1m40 for all the others. With those in separate jobs, `test` would be the longest at roughly 5 to 6 minutes including setup. This is an estimate, not a measurement.

**To settle**:
- How the legs are named. A list kept in the workflow call can miss a leg later added to `[extend.qa]`, so that leg would silently stop running in CI. One job should run whatever the others do not name, or ops should do the splitting.
- The cost. Each job repeats setup (about 40 s with warm caches) and compiles the workspace crates again, because rust-cache keeps only dependencies. Runner minutes go up, and the providers' free minutes are limited.
- Caches. rust-cache's key has the job id but not the matrix entry, so matrix jobs would share one key and the first to finish would decide what is saved. Each needs its own `key`. A new job-level `RUST_*` variable also changes the key.
- Check names. A caller's branch protection may require `rust / qa`, so one job of that name should still report the combined result.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A caller can have its qa legs run in parallel jobs, and a caller that does not set the input sees no change
- [ ] #2 A leg added to the caller's qa gate and named in no job still runs in CI
- [ ] #3 A check named qa fails when any of the split jobs fails or is cancelled
- [ ] #4 Each split job restores and saves its own rust-cache entry
- [ ] #5 test-self covers a split call that passes and one with a failing leg
- [ ] #6 docs/consuming.md documents the input and its cost in runner minutes
- [ ] #7 Wall time and total runner minutes are measured before and after on event0 and recorded here
<!-- AC:END -->
