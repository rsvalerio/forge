#!/usr/bin/env bash
# Exercises private-git-deps.sh: plan's checks of the dependency list (one owner, owner/name
# form, the secret and client id present), and configure's git config: the rewrite of both
# ssh spellings, the header scoped to the owner, the include of the global config already in
# force, a second call for another owner; and clear, which takes the header and rewrites
# back out and leaves the include. Needs only git: no network, no token.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/private-git-deps.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# plan REPOSITORIES [HAS_PRIVATE_KEY] [CLIENT_ID] -> sets $status and $output
plan() {
  : >"$work/out"
  status=0
  REPOSITORIES="$1" HAS_PRIVATE_KEY="${2-true}" CLIENT_ID="${3-Iv1.client}" \
    GITHUB_OUTPUT="$work/out" "$script" plan >"$work/log" 2>&1 || status=$?
  output="$(cat "$work/out")"
}

expect() { # repositories owner names
  plan "$1"
  [ "$status" = 0 ] || fail "'$1' exited $status: $(cat "$work/log")"
  [ "$output" = "owner=$2"$'\n'"names=$3" ] || fail "'$1' wrote: $output"
}

expect_error() { # repositories has-key client-id message
  plan "$1" "$2" "$3"
  [ "$status" != 0 ] || fail "'$1' was accepted"
  [ -z "$output" ] || fail "'$1' failed but still wrote '$output'"
  grep -qF "::error::private-git-deps: $4" "$work/log" \
    || fail "'$1' failed without '$4': $(cat "$work/log")"
}

echo "plan: one owner, names deduplicated, any separator"
expect "valycorp/event0" valycorp event0
expect "valycorp/event0, valycorp/dbsec
  valycorp/event0 valycorp/dbsec.rs" valycorp "event0,dbsec,dbsec.rs"

echo "plan: refuses what would mint the wrong token, naming why"
expect_error "valycorp/event0 rsvalerio/ops" true Iv1.c "'rsvalerio/ops' is not under 'valycorp'. An App installation token covers one owner"
expect_error "" true Iv1.c "'repositories' is empty"
expect_error " , " true Iv1.c "'repositories' is empty"
expect_error "event0" true Iv1.c "'event0' is not an owner/name repository."
expect_error "valycorp/*" true Iv1.c "'valycorp/*' is not an owner/name repository."
expect_error "ssh://git@github.com/valycorp/event0" true Iv1.c "'ssh://git@github.com/valycorp/event0' is not an owner/name repository."
expect_error "valycorp/event0.git" true Iv1.c "'valycorp/event0.git': give the repository name without .git."
expect_error "valycorp/event0" false Iv1.c "no App private key"
expect_error "valycorp/event0" true " " "no App client id"

echo "configure: rewrites, scoped header, include of the previous global config"
home="$work/home"
mkdir -p "$home" "$work/tmp"
printf '[user]\n\tname = Runner\n' >"$home/.gitconfig"
token="ghs_exampleexampleexample"
cfg="$work/tmp/private-git-deps/gitconfig"

# configure OWNER [GIT_CONFIG_GLOBAL] -> appends to $work/env (GITHUB_ENV)
configure() {
  local env=(HOME="$home" XDG_CONFIG_HOME="$home/.config" RUNNER_TEMP="$work/tmp"
    GITHUB_ENV="$work/env" TOKEN="$token" OWNER="$1")
  [ -z "${2:-}" ] || env+=(GIT_CONFIG_GLOBAL="$2")
  env -u GIT_CONFIG_GLOBAL "${env[@]}" "$script" configure >"$work/log" 2>&1 \
    || fail "configure $1 failed: $(cat "$work/log")"
}
g() { HOME="$home" GIT_CONFIG_GLOBAL="$cfg" git "$@"; }
url() { g ls-remote --get-url "$1"; }
header() { g config --get-urlmatch http.extraheader "$1" || true; }

: >"$work/env"
configure valycorp
grep -qxF "GIT_CONFIG_GLOBAL=$cfg" "$work/env" || fail "GIT_CONFIG_GLOBAL not exported: $(cat "$work/env")"
grep -qxF "CARGO_NET_GIT_FETCH_WITH_CLI=true" "$work/env" || fail "git-fetch-with-cli not exported"
[ "$(stat -c %a "$cfg")" = 600 ] || fail "config file is not 0600"
[ "$(g config user.name)" = Runner ] || fail "the previous global config is not included"
grep -qF "$token" "$cfg" && fail "the token is in the config file in clear"
grep -qF "::add-mask::" "$work/log" || fail "the header is not masked"

[ "$(url ssh://git@github.com/valycorp/event0)" = https://github.com/valycorp/event0 ] || fail "ssh:// not rewritten"
[ "$(url git@github.com:valycorp/dbsec.git)" = https://github.com/valycorp/dbsec.git ] || fail "scp form not rewritten"
[ "$(url https://github.com/valycorp/event0)" = https://github.com/valycorp/event0 ] || fail "https changed"
[ "$(url ssh://git@github.com/rsvalerio/ops)" = ssh://git@github.com/rsvalerio/ops ] || fail "another owner rewritten"

expected="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$token" | base64 | tr -d '\n')"
[ "$(header https://github.com/valycorp/event0)" = "$expected" ] || fail "no header for the owner"
[ "$(header https://github.com/valycorp/dbsec.git)" = "$expected" ] || fail "no header for .git URLs"
[ -z "$(header https://github.com/rsvalerio/ops)" ] || fail "header sent to another owner"
[ -z "$(header https://github.com/valycorp-other/x)" ] || fail "header sent to a prefix-sharing owner"
[ -z "$(header https://gitlab.com/valycorp/x)" ] || fail "header sent to another host"

echo "configure: a second call (same owner, then another) adds to the same file"
: >"$work/env"
configure valycorp "$cfg"
[ "$(g config --get-all url.https://github.com/valycorp/.insteadOf | wc -l)" = 2 ] || fail "rewrite duplicated"
[ "$(g config --get-all include.path | wc -l)" = 1 ] || fail "include duplicated"
grep -q GIT_CONFIG_GLOBAL "$work/env" && fail "GIT_CONFIG_GLOBAL exported again"
configure rsvalerio "$cfg"
[ "$(url ssh://git@github.com/rsvalerio/ops)" = https://github.com/rsvalerio/ops ] || fail "second owner not rewritten"
[ "$(url ssh://git@github.com/valycorp/event0)" = https://github.com/valycorp/event0 ] || fail "first owner lost"

echo "configure: an existing GIT_CONFIG_GLOBAL is the one included"
rm -rf "$work/tmp"
printf '[user]\n\tname = Custom\n' >"$work/custom.gitconfig"
configure valycorp "$work/custom.gitconfig"
[ "$(g config user.name)" = Custom ] || fail "GIT_CONFIG_GLOBAL's file not included"

echo "clear: no header or rewrite is left, the include is"
configure rsvalerio "$cfg"
# A checkout of another repository under the same owner, with its own header where
# actions/checkout writes it (https://github.com/, in the repository's config): until
# clear, git sends the dependencies' header there instead, which is why clear exists.
git init -q "$work/checkout"
git -C "$work/checkout" config http.https://github.com/.extraheader "AUTHORIZATION: basic other"
sent() { (cd "$work/checkout" && g config --get-urlmatch http.extraheader https://github.com/rsvalerio/apt); }
[ "$(sent)" = "$expected" ] || fail "the dependencies' header does not win before clear, so clear proves nothing"
HOME="$home" RUNNER_TEMP="$work/tmp" "$script" clear >"$work/log" 2>&1 \
  || fail "clear failed: $(cat "$work/log")"
[ -z "$(header https://github.com/valycorp/event0)" ] || fail "a header survived clear"
[ -z "$(header https://github.com/rsvalerio/apt)" ] || fail "the second owner's header survived clear"
[ "$(url ssh://git@github.com/valycorp/event0)" = ssh://git@github.com/valycorp/event0 ] \
  || fail "a rewrite survived clear"
grep -qF "$(printf 'x-access-token:%s' "$token" | base64 | tr -d '\n')" "$cfg" \
  && fail "the encoded token is still in the config file"
[ "$(g config user.name)" = Custom ] || fail "clear dropped the include"
[ "$(sent)" = "AUTHORIZATION: basic other" ] || fail "the checkout's header is not what git sends after clear"
HOME="$home" RUNNER_TEMP="$work/tmp" "$script" clear >"$work/log" 2>&1 \
  || fail "a second clear failed: $(cat "$work/log")"

echo "clear: a job that never configured has nothing to clear"
HOME="$home" RUNNER_TEMP="$work/nothing" "$script" clear >"$work/log" 2>&1 \
  || fail "clear without a configuration failed: $(cat "$work/log")"

echo "configure: refuses a missing token"
status=0
HOME="$home" RUNNER_TEMP="$work/tmp" GITHUB_ENV="$work/env" TOKEN="" OWNER=valycorp \
  "$script" configure >"$work/log" 2>&1 || status=$?
[ "$status" != 0 ] || fail "configure accepted an empty token"

echo "ok"
