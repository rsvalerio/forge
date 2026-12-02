#!/usr/bin/env bash
# private-git-deps' logic, one subcommand per step of action.yml.
#
#   plan       check the dependency list and split it into the token's owner and names
#   configure  point git at the token for that owner, for the rest of the job
#   clear      stop git sending it, for a workflow whose later steps push to GitHub
#
# plan reads REPOSITORIES (owner/name, comma- or whitespace-separated), CLIENT_ID and
# HAS_PRIVATE_KEY ("true" when the key is set; the key itself never reaches this script)
# and writes `owner` and `names` to GITHUB_OUTPUT.
#
# configure reads TOKEN and OWNER. It writes the credential into a git config file under
# RUNNER_TEMP (which the runner empties when the job ends, on self-hosted runners too) and
# exports GIT_CONFIG_GLOBAL pointing at it, so the token is never in ~/.gitconfig, the
# workspace or any directory a cache or artifact step saves. The file includes whatever
# global config was in force before, so nothing the job had configured is lost. A second
# call in the same job (another owner, as a workflow fetching from two owners would make)
# adds to the same file.
#
# clear reads RUNNER_TEMP only. It removes the headers and rewrites configure wrote, and
# keeps the file and its include. A workflow that fetches private dependencies and then
# writes to GitHub with another token (bump.yml's push, publish-deb.yml's apt-pool-push)
# runs it in between: git sends the header of the most specific matching URL, and
# https://github.com/OWNER/ is more specific than the https://github.com/ actions/checkout
# configures, so for a repository under the same owner the dependencies' read-only token
# would replace the one meant for the write, and the write would be refused.
set -euo pipefail

fail() { echo "::error::private-git-deps: $*" >&2; exit 1; }

plan() {
  local repo owner="" names=() seen=" " repos=()
  read -r -d '' -a repos < <(tr ',' ' ' <<<"${REPOSITORIES:-}") || true
  [ "${HAS_PRIVATE_KEY:-}" = true ] \
    || fail "no App private key. Pass the GH_APP_PRIVATE_KEY secret; Dependabot and fork pull requests do not receive repository secrets."
  [ -n "${CLIENT_ID//[[:space:]]/}" ] \
    || fail "no App client id. Is vars.GH_APP_CLIENT_ID set on the calling repository or its organisation?"
  for repo in "${repos[@]}"; do
    [[ "$repo" =~ ^([A-Za-z0-9][A-Za-z0-9-]*)/([A-Za-z0-9._-]+)$ ]] \
      || fail "'$repo' is not an owner/name repository."
    case "${BASH_REMATCH[2]}" in
      .|..|*.git) fail "'$repo': give the repository name without .git." ;;
    esac
    if [ -z "$owner" ]; then
      owner="${BASH_REMATCH[1]}"
    elif [ "${BASH_REMATCH[1]}" != "$owner" ]; then
      fail "'$repo' is not under '$owner'. An App installation token covers one owner, so every repository in one call must share it: list the dependencies of one owner per call (or per workflow), or move them under one owner."
    fi
    case "$seen" in *" ${BASH_REMATCH[2]} "*) continue ;; esac
    seen+="${BASH_REMATCH[2]} "
    names+=("${BASH_REMATCH[2]}")
  done
  [ -n "$owner" ] || fail "'repositories' is empty: list the private dependencies as owner/name."
  local IFS=,
  echo "Token for ${owner}: ${names[*]} (contents: read)"
  {
    echo "owner=$owner"
    echo "names=${names[*]}"
  } >>"$GITHUB_OUTPUT"
}

configure() {
  [ -n "${TOKEN:-}" ] || fail "no token was minted."
  [[ "${OWNER:-}" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || fail "'${OWNER:-}' is not an owner."
  local dir="${RUNNER_TEMP:?}/private-git-deps" cfg prev header
  cfg="$dir/gitconfig"
  mkdir -p "$dir"
  chmod 700 "$dir"

  if [ "${GIT_CONFIG_GLOBAL:-}" != "$cfg" ]; then
    : >"$cfg"
    chmod 600 "$cfg"
    # What git read as its global config until now, kept in force through an include.
    if [ -n "${GIT_CONFIG_GLOBAL:-}" ]; then
      [ ! -f "$GIT_CONFIG_GLOBAL" ] || git config --file "$cfg" --add include.path "$GIT_CONFIG_GLOBAL"
    else
      for prev in "${XDG_CONFIG_HOME:-$HOME/.config}/git/config" "$HOME/.gitconfig"; do
        [ ! -f "$prev" ] || git config --file "$cfg" --add include.path "$prev"
      done
    fi
    echo "GIT_CONFIG_GLOBAL=$cfg" >>"$GITHUB_ENV"
  fi

  # The header, like actions/checkout's, rather than the token in a rewritten URL: a URL
  # can be echoed by git or cargo in an error, and git records fetched URLs. It is scoped
  # to this owner's repositories, so no other host or owner ever receives it.
  header="$(printf 'x-access-token:%s' "$TOKEN" | base64 | tr -d '\n')"
  echo "::add-mask::$header"
  git config --file "$cfg" "http.https://github.com/${OWNER}/.extraheader" "AUTHORIZATION: basic $header"

  # ssh dependency URLs go over https, where the header applies. Both ssh spellings: the
  # ssh:// URL cargo requires, and the scp-like form a submodule may use.
  local key="url.https://github.com/${OWNER}/.insteadOf" from
  for from in "ssh://git@github.com/${OWNER}/" "git@github.com:${OWNER}/"; do
    grep -qxF "$from" < <(git config --file "$cfg" --get-all "$key" || true) \
      || git config --file "$cfg" --add "$key" "$from"
  done

  # cargo's built-in git (libgit2/gitoxide) honours neither the header nor, reliably, the
  # rewrite. The environment overrides any `net.git-fetch-with-cli` in a .cargo/config.toml.
  echo "CARGO_NET_GIT_FETCH_WITH_CLI=true" >>"$GITHUB_ENV"

  # GIT_CONFIG_GLOBAL needs git 2.32; an older git would silently read ~/.gitconfig.
  [ "$(GIT_CONFIG_GLOBAL="$cfg" git ls-remote --get-url "ssh://git@github.com/${OWNER}/probe")" \
    = "https://github.com/${OWNER}/probe" ] \
    || fail "git did not take the configuration from GIT_CONFIG_GLOBAL; git 2.32 or later is needed."
  echo "git fetches github.com/${OWNER}/ (https and ssh URLs) with the App token; config: $cfg"
}

clear() {
  local cfg="${RUNNER_TEMP:?}/private-git-deps/gitconfig" key
  if [ ! -f "$cfg" ]; then
    echo "no private-git-deps configuration in this job; nothing to clear"
    return 0
  fi
  while IFS= read -r key; do
    git config --file "$cfg" --unset-all "$key"
  done < <(git config --file "$cfg" --name-only \
             --get-regexp '^(http\..+\.extraheader|url\..+\.insteadof)$' | sort -u)
  echo "git no longer sends the private dependencies' token; config: $cfg"
}

case "${1:-}" in
  plan) plan ;;
  configure) configure ;;
  clear) clear ;;
  *) echo "usage: $0 plan|configure|clear" >&2; exit 2 ;;
esac
