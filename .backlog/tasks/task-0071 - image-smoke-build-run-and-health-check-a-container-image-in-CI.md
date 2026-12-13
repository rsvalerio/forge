---
id: TASK-0071
title: 'image-smoke: build, run and health-check a container image in CI'
status: Done
assignee: []
created_date: '2026-12-13 17:00'
updated_date: '2026-12-13 17:00'
labels:
  - ci
dependencies: []
modified_files:
  - actions/image-smoke/action.yml
  - actions/image-smoke/image-smoke.sh
  - ci/fixtures/image-smoke/Dockerfile
  - .github/workflows/test-self.yml
  - docs/consuming.md
  - README.md
priority: medium
ordinal: 1000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
publish-ghcr builds and pushes the image only at release, so a Dockerfile that no longer builds or an image that no longer comes up is found then. Consumers (valypost via ops's docker.yml template) each wrote their own build-and-run job with Docker's actions. image-smoke is the shared step, as deb-service-smoke is for the .deb.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 actions/image-smoke builds a Dockerfile with build-args into the runner's Docker, nothing pushed, layers in the GHA cache
- [x] #2 It runs the image and fails on exit, an unhealthy HEALTHCHECK, a health URL that does not answer, or a timeout, printing the container log
- [x] #3 test-self runs it on a fixture image, healthy and with a failing HEALTHCHECK
- [x] #4 docs/consuming.md documents it and links it from publish-ghcr's binary section
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Checked locally 2026-12-13 against the fixture: healthy (HEALTHCHECK, URL, checks, run-args), HEALTHY=false (unhealthy), a wrong health path (timeout) and an exiting container all behave as intended, and no container is left behind.
<!-- SECTION:NOTES:END -->
