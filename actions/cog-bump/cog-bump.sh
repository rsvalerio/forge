#!/usr/bin/env bash
# Runs `cog bump --auto` for bump.yml and tells its three outcomes apart:
#
#   * nothing to release: exit 0, bumped=false
#   * a release: exit 0, bumped=true plus tag, version and base
#   * anything else (a pre_bump_hook that fails, a bad history, a cog error): exit non-zero
#
# Run in the directory holding cog.toml. SKIP_CI=true passes --skip-ci. Outputs go to
# $GITHUB_OUTPUT. actions/cog-bump/cog-bump.test.sh covers every case against throwaway
# repositories (`ops qa`).
#
# On a 0.x version a breaking commit bumps the minor version, which `--auto` alone does
# not do: see breaking_on_0x.
set -euo pipefail

: "${GITHUB_OUTPUT:?}"

# The bump builds nothing, but a Rust consumer's pre_bump_hooks run `cargo set-version`,
# which runs `cargo metadata`, which probes rustc through the consumer's
# `build.rustc-wrapper` (.cargo/config.toml). The runner has no sccache, so the hook dies
# with "could not execute process \`sccache .../rustc -vV\`". An empty value overrides the
# config and turns the wrapper off (cargo's documented behaviour for both variables), so a
# consumer needs no `env RUSTC_WRAPPER= cargo set-version` of its own.
export RUSTC_WRAPPER="" RUSTC_WORKSPACE_WRAPPER=""

before="$(git rev-parse HEAD)"

# Whether HEAD is on a 0.x version with a breaking commit since its release. `cog bump
# --auto` leaves breaking commits out of account below 1.0: a `fix!` gets a patch and a
# `refactor!` no release. Cargo takes 0.2.3 -> 0.2.4 as compatible, so consumers would
# pick the break up in a routine update.
#
# cog itself answers, so that merges, footers and tags are read by its rules and its
# configuration: in a throwaway clone where the last release is 1.0.0 instead, only a
# breaking commit makes the next one 2.0.0.
#
# No for a repository with no version tag, whose first release is 0.1.0 either way, and
# for a cocogitto monorepo, where `--minor` would not bump the packages.
breaking_on_0x() {
  local version tag commit prefix probe next
  version="$(cog get-version 2>/dev/null)" || return 1
  case "$version" in 0.*) ;; *) return 1 ;; esac
  # `packages` is the table's name before cocogitto 7.
  ! grep -qE "^[[:space:]]*(\[[[:space:]]*)?[\"']?(monorepo|packages)[\"']?[[:space:]]*[].=]" cog.toml \
    || return 1
  tag="$(cog get-version --tag 2>/dev/null)" || return 1
  commit="$(git rev-parse "$tag^{commit}")" || return 1
  prefix="${tag%"$version"}"
  probe="$(mktemp -d)"
  next="$(
    git clone -q --shared --no-tags "$(git rev-parse --show-toplevel)" "$probe/repo" &&
      git -C "$probe/repo" -c tag.gpgsign=false tag "${prefix}1.0.0" "$commit" &&
      cd "$probe/repo" &&
      cog bump --auto --dry-run
  )" || echo "::warning::bump: could not tell whether $tag is followed by a breaking change;" \
             "bumping with --auto." >&2
  rm -rf "$probe"
  [ "$(tail -n1 <<<"$next")" = "${prefix}2.0.0" ]
}

level=--auto
if breaking_on_0x; then
  echo "a breaking change on a 0.x version: bumping the minor version"
  level=--minor
fi

# Decide whether there is anything to release BEFORE bumping, and then require the real
# bump to succeed. Telling the two apart afterwards, by whether HEAD moved, read a failing
# pre_bump_hook (which also leaves HEAD in place) as "nothing to release": the job stayed
# green, closed the failure issue and released nothing (forge TASK-0058).
#
# The dry run prints the next version on stdout and runs no hooks. With nothing to release
# it prints cog's "No conventional commits ... required a bump" instead and exits 0
# (cocogitto 6.5 and 7.0 alike); older releases exited non-zero with that message, which
# is accepted too. Anything else is a failure, not a quiet day.
set +e
plan="$(cog bump "$level" --dry-run)"
status=$?
set -e
printf '%s\n' "$plan"

if grep -q 'No conventional commits .* required a bump' <<<"$plan"; then
  echo "nothing to release: no commit since the last tag calls for a bump"
  echo "bumped=false" >>"$GITHUB_OUTPUT"
  exit 0
fi
if [ "$status" -ne 0 ]; then
  echo "::error::bump: \`cog bump $level --dry-run\` exited $status, so whether there is" \
       "anything to release is unknown. See its output above." >&2
  exit "$status"
fi
next="$(printf '%s\n' "$plan" | sed '/^[[:space:]]*$/d' | tail -n1)"
if ! grep -qE '^[^[:space:]]*[0-9]+\.[0-9]+\.[0-9]+' <<<"$next"; then
  echo "::error::bump: could not read a version from \`cog bump $level --dry-run\`" \
       "(last line: '$next')." >&2
  exit 1
fi
echo "releasing $next"

args=("$level")
[ "${SKIP_CI:-false}" = "true" ] && args+=(--skip-ci)

# There is something to release, so every non-zero exit is a failure: most often a
# pre_bump_hook (`cargo set-version`) that died, which leaves HEAD where it was.
set +e
cog -vvv bump "${args[@]}"
status=$?
set -e
if [ "$status" -ne 0 ]; then
  echo "::error::bump: \`cog bump\` exited $status with $next to release. A failing" \
       "pre_bump_hook is the usual cause; its output is above." >&2
  exit "$status"
fi
if [ "$(git rev-parse HEAD)" = "$before" ]; then
  echo "::error::bump: \`cog bump\` exited 0 with $next to release but created no commit." >&2
  exit 1
fi

tag="$(git tag --points-at HEAD | head -n1)"
if [ -z "$tag" ]; then
  echo "::error::bump: cog created a commit but no tag points at it." >&2
  exit 1
fi

# cog writes a CHANGELOG.md it creates (the first bump) with no final newline, and the
# consumer's end-of-file-fixer then fails every pull request until someone fixes it by
# hand. Later bumps prepend and keep the file's end, so only the first one needs this.
# Every Markdown file the bump commit touched is normalised to end with exactly one
# newline, which also covers a changelog under a custom `changelog.path` or a package's.
fixed=()
while IFS= read -r -d '' f; do
  [ -f "$f" ] || continue
  if [ ! -s "$f" ]; then continue; fi
  content="$(cat "$f"; printf x)"
  content="${content%x}"
  trimmed="$content"
  while [[ "$trimmed" == *$'\n' ]]; do trimmed="${trimmed%?}"; done
  if [ -z "$trimmed" ]; then
    want=""
  else
    want="$trimmed"$'\n'
  fi
  if [ "$content" != "$want" ]; then
    printf '%s' "$want" >"$f"
    git add -- "$f"
    fixed+=("$f")
  fi
done < <(git diff -z --name-only --diff-filter=AM --relative "$before" HEAD -- '*.md')

if [ ${#fixed[@]} -gt 0 ]; then
  # Same message, so --skip-ci's marker survives; hooks are cog's business, not this.
  git commit -q --amend --no-edit --no-verify
  if [ "$(git cat-file -t "$tag")" = tag ]; then
    git tag -f -a "$tag" -m "$(git tag -l --format='%(contents)' "$tag")" >/dev/null
  else
    git tag -f "$tag" >/dev/null
  fi
  printf 'ended with exactly one newline: %s\n' "${fixed[@]}"
fi

{
  echo "bumped=true"
  echo "tag=$tag"
  echo "version=${tag#v}"
  echo "base=$before"
} >>"$GITHUB_OUTPUT"
echo "bumped to $tag"
