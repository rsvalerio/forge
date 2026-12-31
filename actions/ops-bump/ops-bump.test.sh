#!/usr/bin/env bash
# Exercises ops-bump.sh against throwaway repositories with the real ops (mise.toml's pin):
# nothing to release, a release and its outputs, and the failures. The version rules, the
# changelog and the manifests are ops's own tests.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/ops-bump.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# new_repo NAME OPS_TOML: a crate whose only commit is tagged v0.1.0. Identity and signing
# are set per repository, so a developer's global config cannot leak in.
new_repo() {
  repo="$work/$1"
  mkdir -p "$repo/src"
  git -C "$repo" init -q -b main
  git -C "$repo" config user.name "forge test"
  git -C "$repo" config user.email "test@example.invalid"
  git -C "$repo" config commit.gpgsign false
  git -C "$repo" config tag.gpgsign false
  git -C "$repo" remote add origin https://github.com/owner/fixture.git
  printf '%s\n' "$2" >"$repo/.ops.toml"
  printf '[package]\nname = "fixture"\nversion = "0.1.0"\nedition = "2021"\n' >"$repo/Cargo.toml"
  printf 'version = 4\n\n[[package]]\nname = "fixture"\nversion = "0.1.0"\n' >"$repo/Cargo.lock"
  : >"$repo/src/lib.rs"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m "chore: initial commit"
  git -C "$repo" tag v0.1.0
}

# commit MESSAGE: a commit in $repo.
commit() {
  echo "$1" >>"$repo/history.txt"
  git -C "$repo" add history.txt
  git -C "$repo" commit -q -m "$1"
}

# run_bump [ENV=VALUE...]: runs the script in $repo with those variables set; sets $status,
# $output ($GITHUB_OUTPUT) and $log.
run_bump() {
  : >"$work/out"
  status=0
  (cd "$repo" && env GITHUB_OUTPUT="$work/out" SKIP_CI=true "$@" "$script") \
    >"$work/log" 2>&1 || status=$?
  output="$(cat "$work/out")"
  log="$(cat "$work/log")"
}

# refused STATUS MESSAGE: the last run failed so, and left the repository as it was.
refused() {
  [ "$status" = "$1" ] || fail "exited $status, expected $1: $log"
  grep -q "::error::bump: .*$2" <<<"$log" || fail "no annotation with '$2': $log"
  [ -z "$output" ] || fail "a failed bump wrote '$output'"
  [ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] || fail "a failed bump moved HEAD"
  [ "$(git -C "$repo" tag)" = v0.1.0 ] || fail "a failed bump left a tag"
  [ -z "$(git -C "$repo" status --porcelain)" ] || fail "a failed bump left changes"
}

echo "nothing to release: green, bumped=false, HEAD untouched"
new_repo nothing '[bump]'
commit "chore: not releasable"
head="$(git -C "$repo" rev-parse HEAD)"
run_bump
[ "$status" = 0 ] || fail "nothing to release exited $status: $log"
[ "$output" = "bumped=false" ] || fail "nothing to release wrote '$output'"
[ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] || fail "nothing to release moved HEAD"

echo "a release: tag, version and base, with --skip-ci"
new_repo release '[bump]'
commit "feat: something to release"
base="$(git -C "$repo" rev-parse HEAD)"
run_bump
[ "$status" = 0 ] || fail "the release exited $status: $log"
[ "$output" = "bumped=true
tag=v0.2.0
version=0.2.0
base=$base" ] || fail "the release wrote '$output'"
[ "$(git -C "$repo" rev-parse HEAD^)" = "$base" ] || fail "the bump is not one commit on base"
[ "$(git -C "$repo" rev-parse 'v0.2.0^{commit}')" = "$(git -C "$repo" rev-parse HEAD)" ] \
  || fail "v0.2.0 does not point at the bump commit"
git -C "$repo" log -1 --format=%B | grep -qF '[skip ci]' || fail "--skip-ci was not applied"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "the release left changes"
for file in Cargo.toml Cargo.lock; do
  grep -qx 'version = "0.2.0"' "$repo/$file" || fail "$file is not at 0.2.0"
done
(cd "$repo" && ops end-of-file-fixer --check --tracked) >"$work/eof" 2>&1 \
  || fail "end-of-file-fixer rejects the bump: $(cat "$work/eof")"

echo "without skip-ci the marker is left out"
new_repo no-skip '[bump]'
commit "fix: something to release"
run_bump SKIP_CI=false
[ "$status" = 0 ] || fail "the release exited $status: $log"
[ "$(git -C "$repo" log -1 --format=%B)" = "chore(version): v0.1.1" ] \
  || fail "the commit message is '$(git -C "$repo" log -1 --format=%B)'"

echo "a hook that fails fails the step and undoes the bump"
new_repo hook-fails '[bump]
pre_hooks = ["echo hook ran; exit 1"]'
commit "feat: something to release"
head="$(git -C "$repo" rev-parse HEAD)"
run_bump
refused 1 "pre_hooks"
grep -q 'hook ran' <<<"$log" || fail "the hook never ran: $log"

echo "a branch that does not release is refused"
new_repo branch '[bump]
branches = ["release"]'
commit "feat: something to release"
head="$(git -C "$repo" rev-parse HEAD)"
run_bump
refused 2 "refused"

echo "a consumer's rustc wrapper does not reach the hooks"
# shellcheck disable=SC2016  # the hook's shell expands these
new_repo wrapper '[bump]
pre_hooks = ["test -z \"$RUSTC_WRAPPER$RUSTC_WORKSPACE_WRAPPER\""]'
commit "feat: something to release"
run_bump RUSTC_WRAPPER=forge-no-such-wrapper RUSTC_WORKSPACE_WRAPPER=forge-no-such-wrapper
[ "$status" = 0 ] || fail "the wrapper reached the hook: $log"

echo "an ops without \`ops bump\` is named as the problem"
new_repo old-ops '[bump]'
commit "feat: something to release"
head="$(git -C "$repo" rev-parse HEAD)"
mkdir "$work/old"
printf '#!/bin/sh\necho "ops 0.109.0"\n' >"$work/old/ops"
chmod +x "$work/old/ops"
run_bump PATH="$work/old:$PATH"
refused 1 "pin ops 0.110.0 or later"

echo "ok"
