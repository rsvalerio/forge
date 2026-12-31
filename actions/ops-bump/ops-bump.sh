#!/usr/bin/env bash
# Runs `ops bump` for bump.yml, in the root of the repository. ops itself tells "nothing to
# release" (exit 0, bumped=false) from a failure and writes bumped, tag, version and base to
# $GITHUB_OUTPUT. A failed bump leaves no commit, tag or changed file.
#
# SKIP_CI=true passes --skip-ci.
set -euo pipefail

: "${GITHUB_OUTPUT:?}"

err() { echo "::error::bump: $*" >&2; }

# The first ops with `ops bump`.
FLOOR_MINOR=110

version="$(ops --version)" || { err "ops does not run."; exit 1; }
[[ "$version" =~ ^ops\ ([0-9]+)\.([0-9]+)\. ]] \
  || { err "cannot read the ops version from '${version}'."; exit 1; }
if [ "${BASH_REMATCH[1]}" -eq 0 ] && [ "${BASH_REMATCH[2]}" -lt "$FLOOR_MINOR" ]; then
  err "${version} cannot release: pin ops 0.${FLOOR_MINOR}.0 or later in mise.toml, or call" \
    "bump.yml with \`tool-pins: forge\`."
  exit 1
fi

# For a pre_hooks command that calls cargo: the runner has no sccache, so a
# `build.rustc-wrapper` in the caller's .cargo/config.toml would fail it. Empty turns it off.
export RUSTC_WRAPPER="" RUSTC_WORKSPACE_WRAPPER=""

args=(--github-output)
[ "${SKIP_CI:-false}" != true ] || args+=(--skip-ci)

status=0
ops bump "${args[@]}" || status=$?
case "$status" in
  0) ;;
  1) err "a [bump] pre_hooks command failed, so nothing was released; its output is above." ;;
  2) err "\`ops bump\` refused to release; the reason is above." ;;
  *) err "\`ops bump\` failed (exit ${status}); the reason is above." ;;
esac
exit "$status"
