#!/usr/bin/env bash
# Runs lint-commits.sh for every event commits.yml sees, against throwaway repositories. A
# stand-in for ops is used unless `--real-ops` is given, because forge's own ops pin has no
# `lint-commits`; test-self runs it both ways. Every case is judged by whether a refused
# commit was in the range, so it reads the same with either.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/lint-commits.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/config"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null XDG_CONFIG_HOME="$work/config"

fail() { echo "FAIL: $*" >&2; exit 1; }

# stand_in VERSION: an `ops` that reports VERSION and refuses what is not `feat:` or `fix:`.
stand_in() {
  cat >"$work/bin/ops" <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [ "\$1" = --version ]; then echo "ops $1"; exit; fi
[ "\$1" = lint-commits ] && [ \$# = 2 ] || exit 2
case "\$2" in
  --message=*) subjects="\${2#--message=}" ;;
  -*) exit 2 ;;
  *)
    subjects="\$(git log --no-merges --format=%s "\$2" --)" || exit 3
    [ -n "\$subjects" ] || exit 0
    ;;
esac
! grep -vE '^(feat|fix): .' <<<"\$subjects"
EOF
  chmod +x "$work/bin/ops"
}

case "${1:-}" in
  "") stand_in 0.108.0; export PATH="$work/bin:$PATH" ;;
  --real-ops) command -v ops >/dev/null || fail "no ops on PATH"; ops --version ;;
  *) fail "usage: $0 [--real-ops]" ;;
esac

zero=0000000000000000000000000000000000000000
remote="$work/remote"
clone="$work/clone"

# commit MESSAGE: a commit on the remote's current branch; prints its id.
commit() {
  git -C "$remote" commit -q --allow-empty -m "$1"
  git -C "$remote" rev-parse HEAD
}

# main: BAD (refused), then good. A range that reaches past it is refused.
git init -q -b main "$remote"
git -C "$remote" config user.name "forge test"
git -C "$remote" config user.email "test@example.invalid"
bad="$(commit "not conventional")"
main="$(commit "feat: on main")"

git -C "$remote" switch -q -c topic
topic="$(commit "feat: on topic")"
topic_bad="$(commit "also not conventional")"
git -C "$remote" switch -q -c stacked topic
stacked="$(commit "fix: on top of topic")"
git -C "$remote" switch -q -c merged main
commit "feat: before the merge" >/dev/null
git -C "$remote" merge -q --no-ff -m "Merge topic, as git titles it" "$topic"
merged="$(git -C "$remote" rev-parse HEAD)"

git clone -q "$remote" "$clone"

# run VAR=VALUE...: the script in $clone; sets $status and $log.
run() {
  status=0
  (cd "$clone" && env "$@" "$script") >"$work/log" 2>&1 || status=$?
  log="$(cat "$work/log")"
}
passes() { local what="$1"; shift; run "$@"; [ "$status" = 0 ] || fail "$what: exit $status: $log"; }
refuses() { # WHAT PATTERN VAR=VALUE...
  local what="$1" pattern="$2"; shift 2
  run "$@"
  [ "$status" != 0 ] || fail "$what passed: $log"
  grep -qE "$pattern" <<<"$log" || fail "$what: no '$pattern' in: $log"
}

pr=(EVENT=pull_request CHECK_TITLE=true "TITLE=feat: a title" DEFAULT_BRANCH=main)
push=(EVENT=push DEFAULT_BRANCH=main REF=refs/heads/topic)

echo "pull request: the commits from base to head, whatever the base"
passes "a clean pull request" "${pr[@]}" BASE="$main" HEAD="$topic"
refuses "a refused commit" "commits .* refused" "${pr[@]}" BASE="$main" HEAD="$topic_bad"
passes "a pull request into another branch" "${pr[@]}" BASE="$topic_bad" HEAD="$stacked"
passes "a merge commit in the branch" "${pr[@]}" BASE="$main" HEAD="$merged"

echo "pull request: the title"
refuses "a refused title" "title refused" "${pr[@]}" BASE="$main" HEAD="$topic" TITLE="Add login"
refuses "an empty title" "title refused" "${pr[@]}" BASE="$main" HEAD="$topic" TITLE=
refuses "a title that starts with a dash" "title refused" \
  "${pr[@]}" BASE="$main" HEAD="$topic" TITLE="--json"
# shellcheck disable=SC2016  # the title is text, whatever a shell would make of it
refuses "a title with shell syntax" "title refused" \
  "${pr[@]}" BASE="$main" HEAD="$topic" TITLE='"; touch pwned; $(touch pwned) `touch pwned`'
[ -z "$(find "$clone" -name pwned)" ] || fail "the title ran as a command"
passes "a refused title with the check off" \
  "${pr[@]}" BASE="$main" HEAD="$topic" TITLE="Add login" CHECK_TITLE=false
refuses "both at once" "title refused" "${pr[@]}" BASE="$main" HEAD="$topic_bad" TITLE="Add login"
grep -qE "commits .* refused" <<<"$log" || fail "a refused title hid the refused commit: $log"

echo "push: the commits from before to after"
passes "a clean push" "${push[@]}" BEFORE="$bad" AFTER="$main"
refuses "a refused commit" "commits .* refused" "${push[@]}" BEFORE="$topic" AFTER="$topic_bad"

echo "push of a new branch: the commits that are not on the default branch"
passes "a clean new branch" "${push[@]}" BEFORE=$zero AFTER="$topic"
refuses "a refused commit" "commits .* refused" "${push[@]}" BEFORE=$zero AFTER="$topic_bad"
passes "a new branch at the tip of main" "${push[@]}" BEFORE=$zero AFTER="$main"
refuses "an unknown default branch" "origin/trunk is not in this checkout" \
  "${push[@]}" BEFORE=$zero AFTER="$topic" DEFAULT_BRANCH=trunk

echo "push that creates the default branch: its whole history"
refuses "a refused first commit" "commits .* refused" \
  "${push[@]}" REF=refs/heads/main BEFORE=$zero AFTER="$main"
passes "a clean history" \
  "${push[@]}" REF=refs/heads/fresh DEFAULT_BRANCH=fresh BEFORE=$zero \
  AFTER="$(cd "$clone" && git -c user.name=t -c user.email=t@example.invalid \
    commit-tree -m "feat: first" "$main^{tree}")"

echo "push that deletes a branch: nothing to check"
passes "a deleted branch" "${push[@]}" BEFORE="$topic_bad" AFTER=$zero
grep -q "nothing to check" <<<"$log" || fail "a deleted branch was checked: $log"

echo "what cannot be checked fails"
gone=1111111111111111111111111111111111111111
refuses "a missing before" "is not in this checkout" "${push[@]}" BEFORE=$gone AFTER="$topic"
refuses "a missing after" "is not in this checkout" "${push[@]}" BEFORE="$main" AFTER=$gone
refuses "a missing base" "is not in this checkout" "${pr[@]}" BASE=$gone HEAD="$topic"
refuses "an empty head" "not a commit id" "${pr[@]}" BASE="$main" HEAD=
refuses "no push payload" "not a commit id" "${push[@]}"
refuses "a branch name for an id" "not a commit id" "${pr[@]}" BASE=main HEAD="$topic"
refuses "another event" "has no commits to check" EVENT=workflow_dispatch DEFAULT_BRANCH=main
git clone -q --depth 1 --no-single-branch "file://$remote" "$work/shallow"
full="$clone"; clone="$work/shallow"
refuses "a shallow checkout" "shallow" "${pr[@]}" BASE="$main" HEAD="$stacked"
clone="$full"
printf '[bump]\nno_such_key = 1\n' >"$clone/.ops.toml"
if [ "${1:-}" = --real-ops ]; then
  refuses "a config ops rejects" "could not check .* \(exit 2\)" \
    "${push[@]}" BEFORE="$bad" AFTER="$main"
fi
rm "$clone/.ops.toml"

echo "an ops without lint-commits is named"
PATH="$work/bin:$PATH"
for old in 0.103.0 0.107.9; do
  stand_in "$old"
  refuses "ops $old" "ops $old has no .ops lint-commits.: pin ops 0.108.0 or later" \
    "${push[@]}" BEFORE="$bad" AFTER="$main"
done
stand_in 1.0.0
passes "ops 1.0.0" "${push[@]}" BEFORE="$bad" AFTER="$main"

echo "ok"
