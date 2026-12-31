#!/usr/bin/env bash
# Runs release-gate.sh against a stand-in `gh` that serves workflow runs from files. Needs
# jq and yq, and no network.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir "$work/bin"
cat >"$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
# gh api URL --jq FILTER, over $RUNS/<workflow file>
set -euo pipefail
case "$2" in
  "/repos/o/r/actions/workflows/"*"/runs?head_sha=abc&branch=main&status=success&per_page=100") ;;
  *) echo "unexpected request: $2" >&2; exit 1 ;;
esac
file="${2#*/workflows/}"
jq -r "$4" "${RUNS:?}/${file%%/runs*}"
EOF
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" RUNS="$work"
export REPOSITORY=o/r SHA=abc DEFAULT_BRANCH=main

# gate SELF COMMITS: the events with a successful run of each workflow, space-separated
gate() {
  local events file
  for file in test-self.yml test-commits.yml; do
    events="$1"
    shift
    jq -n --arg events "$events" \
      '{workflow_runs: [$events | split(" ")[] | {event: .}]}' >"$work/$file"
  done
  status=0
  "$root/ci/release-gate.sh" >"$work/log" 2>&1 || status=$?
}
passes() { gate "$@"; [ "$status" = 0 ] || fail "'$1' and '$2' exited $status: $(cat "$work/log")"; }
refuses() { # SELF COMMITS WORKFLOW
  gate "$1" "$2"
  [ "$status" != 0 ] || fail "'$1' and '$2' passed"
  grep -q "no successful '$3' run" "$work/log" || fail "no word of $3: $(cat "$work/log")"
}

echo "a push to main that passed both is released"
passes push push
passes "pull_request push" "pull_request push"

echo "a manual Test self run stands in for the tests, not for the commits"
passes workflow_dispatch push
refuses workflow_dispatch "" "Test commits"
refuses "push workflow_dispatch" "" "Test commits"

echo "a run that did not pass, or only a pull request's, is refused"
refuses "" push "Test self"
refuses pull_request push "Test self"
refuses push pull_request "Test commits"

echo "a failing request is refused"
status=0
SHA=other "$root/ci/release-gate.sh" >"$work/log" 2>&1 || status=$?
[ "$status" != 0 ] || fail "a failing gh passed"

echo "test-commits.yml runs for every push to main and every pull request, title edits included"
on() { yq -o=json -I=0 ".on$1" "$root/.github/workflows/test-commits.yml"; }
[ "$(on .push)" = '{"branches":["main"]}' ] || fail "push is $(on .push)"
[ "$(on .pull_request)" = '{"types":["opened","synchronize","reopened","edited"]}' ] \
  || fail "pull_request is $(on .pull_request)"
[ "$(yq '.jobs.commits.if' "$root/.github/workflows/test-commits.yml")" = null ] \
  || fail "the commits job has a condition"

echo "ok"
