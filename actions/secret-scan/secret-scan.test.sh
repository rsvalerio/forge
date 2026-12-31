#!/usr/bin/env bash
# Runs secret-scan.sh with the real gitleaks against throwaway repositories. Needs gitleaks
# (mise.toml's pin) and no network.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/secret-scan.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

fail() { echo "FAIL: $*" >&2; exit 1; }

command -v gitleaks >/dev/null || fail "gitleaks is not on PATH (mise install, or setup-tools: gitleaks)"

repo="$work/repo"
git init -q -b main "$repo"
git -C "$repo" config user.name "forge test"
git -C "$repo" config user.email "test@example.invalid"

# commit FILE CONTENT
commit() {
  printf '%s\n' "$2" >"$repo/$1"
  git -C "$repo" add "$1"
  git -C "$repo" commit -q -m "feat: $1"
}
run() {
  status=0
  (cd "$1" && "$script") >"$work/log" 2>&1 || status=$?
  log="$(cat "$work/log")"
}

echo "a clean history passes"
commit a "nothing here"
run "$repo"
[ "$status" = 0 ] || fail "a clean history exited $status: $log"

echo "a secret that a later commit removed is found, and not printed"
# Built at run time, so this file is not itself a finding.
secret="ghp_$(printf '%s' 'forge test' | git hash-object --stdin | cut -c1-36)"
commit b "token = \"$secret\""
commit b "gone"
run "$repo"
[ "$status" != 0 ] || fail "a secret in the history passed: $log"
grep -q 'RuleID: *github-pat' <<<"$log" || fail "no finding: $log"
! grep -qF "$secret" <<<"$log" || fail "the secret is in the log"

echo "a fingerprint in .gitleaksignore is not a finding"
sed -n 's/^Fingerprint: //p' <<<"$log" >"$repo/.gitleaksignore"
run "$repo"
[ "$status" = 0 ] || fail "an ignored finding exited $status: $log"

# merge FILE OURS BRANCH...: change OURS on main and a file named after each BRANCH on it,
# merge them, and put a secret in FILE in the merge commit alone
merge() {
  local file="$1" ours="$2" branch
  shift 2
  for branch in "$@"; do
    git -C "$repo" checkout -q -b "$branch" main
    commit "${branch%-*}" "$branch"
  done
  git -C "$repo" checkout -q main
  commit "$ours" "main's own"
  git -C "$repo" merge -q --no-commit "$@" >"$work/merge" 2>&1 || true
  printf 'token = "%s"\n' "$secret" >"$repo/$file"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m "merge $*"
  [ "$(git -C "$repo" log --no-merges --format=%H -S"$secret" -- "$file" | wc -l)" -eq 0 ] \
    || fail "$file has the secret outside the merge"
}
finds_in_merge() { # FILE
  run "$repo"
  [ "$status" != 0 ] || fail "a secret only in a merge commit passed: $log"
  grep -q "^Fingerprint: $(git -C "$repo" rev-parse HEAD):.*$1:github-pat" <<<"$log" \
    || fail "no finding in $1: $log"
  # Ignored from here on, so the next case has only its own.
  sed -n 's/^Fingerprint: //p' <<<"$log" >>"$repo/.gitleaksignore"
  run "$repo"
  [ "$status" = 0 ] || fail "an ignored finding in a merge exited $status: $log"
}

echo "a secret in a conflict's resolution is found"
merge conflict conflict conflict-side
grep -q CONFLICT "$work/merge" || fail "the merge did not conflict: $(cat "$work/merge")"
finds_in_merge conflict

echo "a secret added to a clean merge is found"
merge added main-1 clean-side
! grep -q CONFLICT "$work/merge" || fail "the merge conflicted"
finds_in_merge added

echo "a secret added to a merge of three is found"
merge octopus main-2 left-side right-side
[ "$(git -C "$repo" rev-list --parents -n1 HEAD | wc -w)" -eq 4 ] || fail "not a merge of three"
finds_in_merge octopus

echo "a scan that cannot read the history fails"
git clone -q --depth 1 "file://$repo" "$work/shallow"
run "$work/shallow"
[ "$status" != 0 ] || fail "a shallow checkout passed: $log"
git init -q "$work/empty"
run "$work/empty"
[ "$status" != 0 ] || fail "a repository with no HEAD passed: $log"
grep -q 'did not scan' <<<"$log" || fail "no reason given: $log"

echo "ok"
