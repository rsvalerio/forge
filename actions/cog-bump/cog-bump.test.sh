#!/usr/bin/env bash
# Exercises cog-bump.sh against throwaway repositories with the real cocogitto: nothing to
# release ends green with bumped=false, a failing pre_bump_hook fails (it used to read as
# "nothing to release", forge TASK-0058), a consumer's rustc wrapper does not reach the
# hooks (TASK-0059), and a release writes its outputs and a CHANGELOG.md that ends with
# exactly one newline (TASK-0060). A breaking commit on 0.x bumps the minor version. Needs cog (test-self's `ops qa` job installs it at
# mise.toml's pin) and no network or token; the cargo case runs where cargo is on PATH,
# and the end-of-file-fixer check where ops is.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/cog-bump.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

command -v cog >/dev/null || fail "cog is not on PATH (mise install, or setup-tools: cocogitto)"

# new_repo NAME COG_TOML: a repository whose only commit is tagged v0.1.0. Identity and
# signing are set per repository, so a developer's global config cannot leak in.
new_repo() {
  repo="$work/$1"
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  git -C "$repo" config user.name "forge test"
  git -C "$repo" config user.email "test@example.invalid"
  git -C "$repo" config commit.gpgsign false
  git -C "$repo" config tag.gpgsign false
  printf '%s\n' "$2" >"$repo/cog.toml"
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

echo "nothing to release: green, bumped=false, HEAD untouched"
new_repo nothing 'tag_prefix = "v"'
commit "chore: not releasable"
head="$(git -C "$repo" rev-parse HEAD)"
run_bump
[ "$status" = 0 ] || fail "nothing to release exited $status: $log"
[ "$output" = "bumped=false" ] || fail "nothing to release wrote '$output'"
[ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] || fail "nothing to release moved HEAD"

echo "a failing pre_bump_hook fails the step"
new_repo hook-fails 'tag_prefix = "v"
pre_bump_hooks = ["sh -c '"'"'echo hook ran; exit 1'"'"'"]'
commit "feat: something to release"
run_bump
[ "$status" != 0 ] || fail "a failing hook was accepted: $log"
grep -q 'hook ran' <<<"$log" || fail "the hook never ran: $log"
grep -q '::error::bump: .cog bump. exited' <<<"$log" || fail "no error annotation: $log"
! grep -q '^bumped=' <<<"$output" || fail "a failing hook still wrote '$output'"

echo "a dry run that fails fails the step"
new_repo bad-config 'tag_prefix = "v"'
printf 'this is = = not toml\n' >"$repo/cog.toml"
git -C "$repo" commit -q -am "feat: break cog.toml"
run_bump
[ "$status" != 0 ] || fail "an unreadable cog.toml was accepted: $log"
[ -z "$output" ] || fail "a failed dry run still wrote '$output'"

echo "a release: tag, version and base, with --skip-ci"
new_repo release 'tag_prefix = "v"'
commit "feat: something to release"
base="$(git -C "$repo" rev-parse HEAD)"
run_bump
[ "$status" = 0 ] || fail "the release exited $status: $log"
expected="bumped=true
tag=v0.2.0
version=0.2.0
base=$base"
[ "$output" = "$expected" ] || fail "the release wrote '$output'"
[ "$(git -C "$repo" rev-parse HEAD^)" = "$base" ] || fail "the bump is not one commit on base"
[ "$(git -C "$repo" rev-parse 'v0.2.0^{commit}')" = "$(git -C "$repo" rev-parse HEAD)" ] \
  || fail "v0.2.0 does not point at the bump commit"
git -C "$repo" log -1 --format=%B | grep -qF '[skip ci]' || fail "--skip-ci was not applied"

# ends_with_one_newline FILE
ends_with_one_newline() {
  [ -s "$1" ] || fail "$1 is missing or empty"
  [ "$(tail -c1 "$1" | od -An -c | tr -d ' ')" = '\n' ] || fail "$1 has no final newline"
  [ "$(tail -c2 "$1" | od -An -c | tr -d ' ')" != '\n\n' ] || fail "$1 ends with a blank line"
}

echo "the first bump's new CHANGELOG.md ends with exactly one newline"
ends_with_one_newline "$repo/CHANGELOG.md"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "the fix was left uncommitted"
if command -v ops >/dev/null; then
  (cd "$repo" && ops end-of-file-fixer --check --tracked) >"$work/eof" 2>&1 \
    || fail "end-of-file-fixer rejects the bump: $(cat "$work/eof")"
fi

echo "a later bump keeps it that way"
commit "fix: something else"
base="$(git -C "$repo" rev-parse HEAD)"
run_bump
[ "$status" = 0 ] || fail "the second release exited $status: $log"
grep -qx 'tag=v0.2.1' <<<"$output" || fail "the second release wrote '$output'"
ends_with_one_newline "$repo/CHANGELOG.md"
[ "$(git -C "$repo" rev-parse 'v0.2.1^{commit}')" = "$(git -C "$repo" rev-parse HEAD)" ] \
  || fail "v0.2.1 does not point at the bump commit"

echo "a consumer's rustc wrapper does not reach the hooks"
new_repo wrapper 'tag_prefix = "v"
pre_bump_hooks = ["sh check-env.sh"]'
cat >"$repo/check-env.sh" <<'EOF'
set -eu
[ "${RUSTC_WRAPPER-unset}" = "" ] || { echo "RUSTC_WRAPPER is '${RUSTC_WRAPPER-unset}'"; exit 1; }
[ "${RUSTC_WORKSPACE_WRAPPER-unset}" = "" ] \
  || { echo "RUSTC_WORKSPACE_WRAPPER is '${RUSTC_WORKSPACE_WRAPPER-unset}'"; exit 1; }
EOF
git -C "$repo" add check-env.sh
commit "feat: something to release"
run_bump RUSTC_WRAPPER=forge-no-such-wrapper RUSTC_WORKSPACE_WRAPPER=forge-no-such-wrapper
[ "$status" = 0 ] || fail "the wrapper reached the hook: $log"

# released NAME TAG COMMIT...: from v0.1.0 plus those commits, the bump tags TAG, or
# nothing when TAG is "none". A COMMIT may be a tag to put on HEAD, as tag:v0.1.1, or a
# merge of a branch holding one chore, as merge:MESSAGE. $config is the cog.toml.
config='tag_prefix = "v"'
released() {
  local name="$1" expected="$2" message got
  shift 2
  new_repo "$name" "$config"
  for message in "$@"; do
    case "$message" in
      tag:*) git -C "$repo" tag "${message#tag:}" ;;
      merge:*)
        git -C "$repo" checkout -q -b topic
        commit "chore: on a branch"
        git -C "$repo" checkout -q main
        git -C "$repo" merge -q --no-ff -m "${message#merge:}" topic
        ;;
      *) commit "$message" ;;
    esac
  done
  run_bump
  [ "$status" = 0 ] || fail "$name exited $status: $log"
  got="$(sed -n 's/^tag=//p' <<<"$output")"
  [ "${got:-none}" = "$expected" ] || fail "$name released '${got:-none}', expected $expected: $log"
}

echo "on 0.x a breaking commit of any type bumps the minor version"
released breaking-fix v0.2.0 "fix!: a"
released breaking-scope v0.2.0 "fix(api)!: a" "fix: b"
released breaking-chore v0.2.0 "chore!: a"
released breaking-footer v0.2.0 $'fix: a\n\nBREAKING CHANGE: b'
released breaking-footer-newline v0.2.0 $'fix: a\n\nBREAKING CHANGE:\nb'
released breaking-merge v0.2.0 "merge:fix!: a"
released foreign-tag v0.2.0 "fix!: a" tag:0.1.0 "fix: b"

echo "on 0.x anything else bumps as before"
released plain-fix v0.1.1 "fix: a"
released plain-feat v0.2.0 "feat: a"
released quoted-in-a-body v0.1.1 $'fix: a\n\nfix!: is only quoted here'
released already-released v0.1.2 "fix!: a" tag:v0.1.1 "fix: b"
config='tag_prefix = "v"
ignore_merge_commits = true'
released ignored-merge none "merge:fix!: a"

echo "a tag prefix holding digits"
new_repo digits 'tag_prefix = "release2-v"'
git -C "$repo" tag release2-v0.1.0
commit "fix!: a"
run_bump
grep -qx 'tag=release2-v0.2.0' <<<"$output" || fail "a prefix with digits released '$output': $log"

echo "a monorepo keeps --auto, which bumps its packages"
new_repo monorepo 'tag_prefix = "v"
[monorepo.packages]
pkg = { path = "pkg" }'
mkdir "$repo/pkg"
echo a >"$repo/pkg/a"
git -C "$repo" add pkg
commit "chore: a package"
git -C "$repo" tag -f v0.1.0 >/dev/null
git -C "$repo" tag pkg-v0.1.0
echo b >"$repo/pkg/a"
git -C "$repo" add pkg
commit "fix!: a"
run_bump
[ "$status" = 0 ] || fail "the monorepo bump exited $status: $log"
git -C "$repo" tag | grep -qx 'pkg-v0.1.1' || fail "no package was bumped: $(git -C "$repo" tag) $log"
config='tag_prefix = "v"'

echo "from 1.0 on a breaking commit bumps the major version"
released stable-breaking v2.0.0 tag:v1.0.0 "fix!: a"

# What valycheck hit: `cargo set-version` runs `cargo metadata`, which probes rustc through
# .cargo/config.toml's build.rustc-wrapper. cargo-edit may be missing; `cargo metadata` is
# the call that failed, so it stands in for the hook.
if command -v cargo >/dev/null; then
  echo "a .cargo/config.toml rustc-wrapper does not break cargo in the hooks"
  new_repo cargo-wrapper 'tag_prefix = "v"
pre_bump_hooks = ["cargo metadata --format-version 1 --offline"]'
  mkdir -p "$repo/src" "$repo/.cargo"
  printf '[package]\nname = "fixture"\nversion = "0.1.0"\nedition = "2021"\n' >"$repo/Cargo.toml"
  : >"$repo/src/lib.rs"
  printf '[build]\nrustc-wrapper = "forge-no-such-wrapper"\n' >"$repo/.cargo/config.toml"
  (cd "$repo" && RUSTC_WRAPPER="" cargo generate-lockfile --offline -q)
  git -C "$repo" add -A
  commit "feat: a crate"
  if (cd "$repo" && cargo metadata --format-version 1 --offline >/dev/null 2>&1); then
    fail "the fixture's wrapper does not break cargo, so this proves nothing"
  fi
  run_bump
  [ "$status" = 0 ] || fail "the rustc wrapper broke the hook: $log"
else
  echo "skipped: no cargo on PATH for the .cargo/config.toml case"
fi

echo "ok"
