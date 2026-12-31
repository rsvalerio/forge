#!/usr/bin/env bash
# Check the commits an event brings, and a pull request's title, with `ops lint-commits`.
# Runs in the repository, which must be checked out with its full history.
#
# Configured through the environment (action.yml fills it from the event):
#   EVENT                 pull_request or push
#   BASE  HEAD            pull_request: the two ends
#   BEFORE  AFTER  REF    push: the two ends, all zeros where there is none, and the ref
#   DEFAULT_BRANCH        push: the repository's default branch
#   CHECK_TITLE  TITLE    pull_request: whether to check the title, and the title
set -euo pipefail

err() { echo "::error::lint-commits: $*" >&2; exit 1; }

# The first ops with `lint-commits`.
FLOOR_MINOR=108

require_ops() {
  local version
  version="$(ops --version)" || err "ops does not run."
  [[ "$version" =~ ^ops\ ([0-9]+)\.([0-9]+)\. ]] \
    || err "cannot read the ops version from '${version}'."
  if [ "${BASH_REMATCH[1]}" -eq 0 ] && [ "${BASH_REMATCH[2]}" -lt "$FLOOR_MINOR" ]; then
    err "${version} has no \`ops lint-commits\`: pin ops 0.${FLOOR_MINOR}.0 or later in" \
      "mise.toml, or call commits.yml with \`tool-pins: forge\`."
  fi
}

is_zero() { [[ "$1" =~ ^0+$ ]]; }

# commit WHAT ID: prints ID if it is the full id of a commit in this checkout.
commit() {
  [[ "$2" =~ ^[0-9a-f]{40,64}$ ]] || err "$1 is '$2', not a commit id."
  git cat-file -e "$2^{commit}" 2>/dev/null \
    || err "$1, $2, is not in this checkout, so its commits cannot be checked. A force push" \
      "that drops commits does this."
  printf '%s\n' "$2"
}

# Prints the revisions to check, or nothing when the push deletes its branch. Each step
# returns its failure itself: `set -e` is off inside a command substitution.
event_range() {
  local from to
  case "${EVENT:-}" in
    pull_request)
      from="$(commit "the base" "${BASE:-}")" || return
      to="$(commit "the head" "${HEAD:-}")" || return
      ;;
    push)
      if is_zero "${AFTER:-}"; then return; fi
      to="$(commit "the pushed commit" "${AFTER:-}")" || return
      if ! is_zero "${BEFORE:-}"; then
        from="$(commit "the commit before the push" "${BEFORE:-}")" || return
      elif [ "${REF:-}" = "refs/heads/${DEFAULT_BRANCH:?}" ]; then
        # The push that creates the default branch: every commit is new.
        printf '%s\n' "$to"
        return
      else
        from="$(git rev-parse --verify --quiet "refs/remotes/origin/${DEFAULT_BRANCH}^{commit}")" \
          || err "origin/${DEFAULT_BRANCH} is not in this checkout, so the new branch's own" \
            "commits are unknown."
      fi
      ;;
    *) err "a '${EVENT:-}' event has no commits to check; call this on pull_request or push." ;;
  esac
  printf '%s..%s\n' "$from" "$to"
}

# lint WHAT ARG: 0 clean, 1 refused. Any other end stops the script.
lint() {
  local status=0
  echo "${1}:"
  ops lint-commits "$2" || status=$?
  case "$status" in
    0) ;;
    1) echo "::error::lint-commits: ${1} refused, see the log for the reason." >&2; return 1 ;;
    *) err "\`ops lint-commits\` could not check ${1} (exit ${status})." ;;
  esac
}

require_ops
# A shallow history can hold both ends of a range and still miss commits between them.
[ "$(git rev-parse --is-shallow-repository)" = false ] \
  || err "the checkout is shallow; check out with \`fetch-depth: 0\`."

refused=0
range="$(event_range)"
if [ -n "$range" ]; then
  lint "commits ${range}" "$range" || refused=1
else
  echo "the push deletes ${REF:-its branch}: nothing to check"
fi
if [ "${EVENT}" = pull_request ] && [ "${CHECK_TITLE:-true}" = true ]; then
  # With `=`, so a title that starts with a dash is not read as an option.
  lint "the pull request's title" "--message=${TITLE:-}" || refused=1
fi
exit "$refused"
