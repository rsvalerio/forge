#!/usr/bin/env bash
# Decides what releases the repository in the current directory:
#
#   * cog.toml: cocogitto, whatever .ops.toml says
#   * no cog.toml, and a [bump] table in .ops.toml: ops
#   * neither: an error
#
# So a repository on cog can add [bump.types] for `ops lint-commits` without changing how it
# releases, and deleting cog.toml is the switch.
#
# Configured through the environment (see action.yml): INSTALL_TOOLS, RUST_TOOLCHAIN.
# Writes engine, tools and rust-toolchain to $GITHUB_OUTPUT.
set -euo pipefail

: "${GITHUB_OUTPUT:?}"

# Whether .ops.toml configures `bump`: as [bump] or [bump.<key>], or as a key above the first
# table. A `bump` key inside another table, such as [commands], is something else.
has_bump_table() {
  [ -f .ops.toml ] || return 1
  awk '
    /^[[:space:]]*\[/ {
      in_table = 1
      if ($0 ~ /^[[:space:]]*\[[[:space:]]*["\047]?bump["\047]?[[:space:]]*[].]/) found = 1
    }
    !in_table && /^[[:space:]]*["\047]?bump["\047]?[[:space:]]*[.=]/ { found = 1 }
    END { exit !found }' .ops.toml
}

tools="${INSTALL_TOOLS:-}"
toolchain="${RUST_TOOLCHAIN-auto}"
if [ -f cog.toml ]; then
  engine=cog
  reason="cog.toml"
  tools="${tools:-cargo-edit,cocogitto}"
  [ "$toolchain" != auto ] || toolchain=stable
elif has_bump_table; then
  engine=ops
  reason="[bump] in .ops.toml, and no cog.toml"
  # ops edits the manifests itself, so it needs neither cargo-edit nor cargo.
  [ "$toolchain" != auto ] || toolchain=""
  if ! grep -qE '(^|[,[:space:]])ops(@|[,[:space:]]|$)' <<<"$tools"; then
    tools="ops${tools:+,$tools}"
  fi
else
  echo "::error::bump: $(pwd) has neither a cog.toml nor a [bump] table in .ops.toml, so" \
       "nothing says how to release it." >&2
  exit 1
fi

{
  echo "engine=$engine"
  # On one line: a newline in the caller's list would start another output.
  echo "tools=$(tr -s '[:space:]' ' ' <<<"$tools" | sed 's/ $//')"
  echo "rust-toolchain=$toolchain"
} >>"$GITHUB_OUTPUT"
echo "releasing with $engine ($reason)"
