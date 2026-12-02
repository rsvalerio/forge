#!/usr/bin/env bash
# forge's static checks, one per subcommand. `ops verify` (.ops.toml) calls each one, and
# test-self.yml's `ops verify` check runs it, so a new subcommand is wired in .ops.toml only.
#
#   ci/lint.sh shellcheck | executable | action-yml | release-template
#
# Run from the repository root. Errors go to stderr (ops shows a failing step's stderr)
# as GitHub `::error` annotations, which the runner parses on either stream and
# which read fine in a terminal too.
set -euo pipefail
shopt -s globstar nullglob

# Every shell script forge ships or runs itself.
scripts() {
  local s=(actions/**/*.sh ci/**/*.sh)
  [ ${#s[@]} -eq 0 ] || printf '%s\n' "${s[@]}"
}

check_shellcheck() {
  local files
  mapfile -t files < <(scripts)
  printf 'checking %s\n' "${files[@]}"
  shellcheck "${files[@]}" >&2
}

check_executable() {
  local f status=0
  while IFS= read -r f; do
    [ -x "$f" ] || { echo "::error file=$f::not executable (chmod +x)" >&2; status=1; }
  done < <(scripts)
  return $status
}

# yq fails on a file that is not valid YAML, so an unparseable action.yml fails here as
# "missing required key" rather than slipping through. actionlint only reads an
# action.yml through a workflow's local `uses: ./actions/...`, so it is not a substitute.
check_action_yml() {
  local dir f key status=0
  for dir in actions/*/; do
    f="${dir}action.yml"
    if [ ! -f "$f" ]; then
      echo "::error::${dir} has no action.yml" >&2; status=1; continue
    fi
    for key in name description runs; do
      yq -e ".${key}" "$f" >/dev/null 2>&1 \
        || { echo "::error file=$f::missing required key '${key}' (or not valid YAML)" >&2; status=1; }
    done
    [ "$(yq -r '.runs.using' "$f" 2>/dev/null)" = "composite" ] \
      || { echo "::error file=$f::runs.using must be 'composite'" >&2; status=1; }
  done
  return $status
}

# templates/.github/workflows/release.yml calls three local wrappers, which only exist in a
# consumer. A plain `actionlint` here would not lint it (it reads .github/workflows/
# only), and in place it would resolve `./.github/workflows/publish-*.yml` to forge's own
# workflows, whose inputs differ. So it is linted in a scratch repository next to the
# wrappers docs/consuming.md gives (ci/fixtures/release-template/), by actionlint and by
# `ops lint-actions`, which holds it to the SHA pins and the no-`secrets: inherit` rule.
# The shellcheck findings ignored are in dist's own run: blocks, which the template keeps
# verbatim so that it diffs cleanly against dist's output.
check_release_template() {
  local dir
  dir="$(mktemp -d)"
  # shellcheck disable=SC2064 # expand now: the path is fixed and the trap outlives local
  trap "rm -rf '${dir}'" EXIT
  cp -R ci/fixtures/release-template/. "$dir"/
  cp templates/.github/workflows/release.yml "$dir/.github/workflows/release.yml"
  # Not `( ... ) || ...`: set -e is off inside a subshell whose status a || tests.
  local status=0
  git -C "$dir" init -q .
  (cd "$dir" && actionlint -ignore 'shellcheck reported issue in this script: SC(2086|2129):' >&2) || status=1
  (cd "$dir" && ops lint-actions --allow rsvalerio/forge/ >&2) || status=1
  [ "$status" -eq 0 ] \
    || echo "::error file=templates/.github/workflows/release.yml::fails actionlint or ops lint-actions (output above)" >&2
  return $status
}

case "${1:-}" in
  shellcheck) check_shellcheck ;;
  executable) check_executable ;;
  action-yml) check_action_yml ;;
  release-template) check_release_template ;;
  *)
    echo "usage: $0 shellcheck|executable|action-yml|release-template" >&2
    exit 2
    ;;
esac
