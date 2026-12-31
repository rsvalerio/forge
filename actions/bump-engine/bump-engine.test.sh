#!/usr/bin/env bash
# Exercises bump-engine.sh: which engine each combination of cog.toml and .ops.toml picks,
# and what it asks to install.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="${here}/bump-engine.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# choose COG OPS [ENV=VALUE...]: runs the script with that cog.toml and .ops.toml ("-" for
# none); sets $status, $output ($GITHUB_OUTPUT) and $log.
choose() {
  local dir="$work/repo"
  rm -rf "$dir"
  mkdir "$dir"
  [ "$1" = - ] || printf '%s\n' "$1" >"$dir/cog.toml"
  [ "$2" = - ] || printf '%s\n' "$2" >"$dir/.ops.toml"
  shift 2
  : >"$work/out"
  status=0
  (cd "$dir" && env GITHUB_OUTPUT="$work/out" "$@" "$script") >"$work/log" 2>&1 || status=$?
  output="$(cat "$work/out")"
  log="$(cat "$work/log")"
}

# expect ENGINE TOOLS TOOLCHAIN: what the last choose wrote.
expect() {
  [ "$status" = 0 ] || fail "exited $status: $log"
  [ "$output" = "engine=$1
tools=$2
rust-toolchain=$3" ] || fail "expected '$1', '$2' and '$3', got: $output"
}

echo "cog.toml alone is cog"
choose 'tag_prefix = "v"' -
expect cog cargo-edit,cocogitto stable

echo "cog.toml wins over [bump]"
choose 'tag_prefix = "v"' '[bump]'
expect cog cargo-edit,cocogitto stable

echo "[bump] alone is ops, with no cargo"
for table in '[bump]' '[bump.types]' '  [ bump ] # a comment' '["bump"]' "['bump'.types]" \
  'bump = { tag_prefix = "v" }' 'bump.tag_prefix = "v"'; do
  choose - "$table"
  expect ops ops ""
done
choose - $'[commands.verify]\ncommands = []\n\n[bump]\nbranches = ["main"]'
expect ops ops ""

echo "neither is an error, and so is what only looks like [bump]"
for config in - '[qa]' '# [bump]' '[bumper]' '[commands.bump]' $'[commands]\nbump = { program = "x" }'; do
  choose - "$config"
  [ "$status" != 0 ] || fail "'$config' was accepted: $output"
  [ -z "$output" ] || fail "'$config' failed but wrote '$output'"
  grep -q '::error::bump: .* neither' <<<"$log" || fail "'$config' gave no annotation: $log"
done

echo "the caller's tools and toolchain are kept"
choose 'tag_prefix = "v"' - INSTALL_TOOLS=cocogitto@6.5.0 RUST_TOOLCHAIN=1.98.0
expect cog cocogitto@6.5.0 1.98.0
choose - '[bump]' INSTALL_TOOLS=cargo-edit RUST_TOOLCHAIN=stable
expect ops ops,cargo-edit stable
choose - '[bump]' "INSTALL_TOOLS=yq, ops@0.110.0"
expect ops "yq, ops@0.110.0" ""
choose - '[bump]' INSTALL_TOOLS=cargo-ops
expect ops ops,cargo-ops ""
choose 'tag_prefix = "v"' - RUST_TOOLCHAIN=
expect cog cargo-edit,cocogitto ""

echo "a list over several lines stays one output"
choose 'tag_prefix = "v"' - $'INSTALL_TOOLS=cocogitto\nengine=ops\n'
expect cog "cocogitto engine=ops" stable

echo "ok"
