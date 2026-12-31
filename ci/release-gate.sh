#!/usr/bin/env bash
# Fail unless forge's own workflows passed on SHA, on the default branch. release.yml runs
# it before it writes a ref.
#
# Configured through the environment: GH_TOKEN  REPOSITORY  SHA  DEFAULT_BRANCH
set -euo pipefail

# require NAME FILE EVENT...: a successful run of FILE on SHA, raised by one of EVENT. A
# pull-request run on the same commit (a fork's branch can be named `main`) says nothing
# about main's.
require() { # `set -e` is off in here, since its callers test it.
  local name="$1" file="$2" events green
  shift 2
  events="$(printf ' or .event == "%s"' "$@")"
  green="$(gh api \
    "/repos/${REPOSITORY:?}/actions/workflows/${file}/runs?head_sha=${SHA:?}&branch=${DEFAULT_BRANCH:?}&status=success&per_page=100" \
    --jq "[.workflow_runs[] | select(${events# or })] | length")" || return
  if [ "$green" -eq 0 ]; then
    echo "::error::release: no successful '${name}' run for ${SHA}. Wait for it, or re-run" \
      "it from the Actions tab." >&2
    return 1
  fi
}

failed=0
require "Test self" test-self.yml push workflow_dispatch || failed=1
# Not part of `Test self`, whose manual runs have no commits to check.
require "Test commits" test-commits.yml push || failed=1
exit "$failed"
