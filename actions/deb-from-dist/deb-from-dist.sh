#!/usr/bin/env bash
# Repackage cargo-dist linux-gnu tarballs into one .deb per architecture, or package one
# locally built binary. No compile, no Docker, no Rust toolchain: unpack, stage with a
# control file, `dpkg-deb --build`.
#
# Configured through the environment (see action.yml for the meaning of each):
#   ARTIFACTS_DIR | TAG (+ REPOSITORY) | BINARY (+ ARCH, DOCS)   exactly one source
#   VERSION  APP  PACKAGE  DESCRIPTION  MAINTAINER  SECTION  DEPENDS  HOMEPAGE
#   TARGETS  INSTALL_PATH  INCLUDE_DOCS  OUTPUT_DIR  LIBC_DEPENDS
#   SPEC   a YAML file holding the package's fields, shared by CI and the release
#   Service mode, all optional: SOURCE_DIR  SYSTEMD_UNITS  CONFFILES  FILES  SYSTEM_USER
#   STATE_DIR  STATE_DIR_MODE  PREINST_FRAGMENT  POSTINST_FRAGMENT  PRERM_FRAGMENT
#   POSTRM_FRAGMENT
#
# With none of the service-mode inputs set the package is the binary plus docs, with no
# maintainer scripts, exactly as before they existed. Any of them adds the files and
# generates the maintainer scripts that create the user and state directory, apply file
# ownership and drive systemd.
#
# Prints the absolute path of every .deb it built on stdout, one per line; everything
# else goes to stderr.
set -euo pipefail
# Intermediate directories (usr/, usr/share/) take their mode from the umask, and a
# group-writable /usr in the package is wrong whatever the runner happens to default to.
umask 022

err() { echo "::error::deb-from-dist: $*" >&2; exit 1; }

# --- Package spec -------------------------------------------------------------------------
# One file in the caller's repository that says what the package is, so the release
# (publish-deb-dist) and the CI job that tests the package build it from the same fields
# instead of two `with:` blocks kept alike by hand. Its keys are the input names. Where
# the binary comes from and which version it is (the source inputs, arch, version,
# targets, docs, output-dir) belong to the run, not the package, and are not accepted.
#
# There is no precedence to remember: a field set inline and in the spec with different
# values fails. An inline value left empty takes the spec's, and equal values pass.
SPEC="${SPEC:-}"
SOURCE_DIR="${SOURCE_DIR:-$PWD}"
spec_keys=(app package-name description maintainer section depends homepage install-path
  include-docs libc-depends systemd-units conffiles files system-user state-dir
  state-dir-mode preinst-fragment postinst-fragment prerm-fragment postrm-fragment)

# The environment variable an input arrives in: its name in capitals, bar package-name.
spec_var() {
  local v="${1^^}"
  [ "$1" != package-name ] || v=PACKAGE
  echo "${v//-/_}"
}
# A YAML `|` block ends in a newline a one-line value does not have.
rtrim() { printf '%s' "${1%"${1##*[![:space:]]}"}"; }
# For an error message: on one line.
shown() { local s="$1"; printf '%s' "${s//$'\n'/\\n}"; }

if [ -n "$SPEC" ]; then
  spec_file="$SPEC"
  [[ "$spec_file" == /* ]] || spec_file="${SOURCE_DIR}/${spec_file}"
  [ -f "$spec_file" ] || err "spec '$SPEC' is not a file (relative paths resolve against '${SOURCE_DIR}')."
  # Its expressions are not jq's, and not the Python yq's either.
  { command -v yq >/dev/null && yq --version 2>/dev/null | grep -q mikefarah; } \
    || err "'spec' needs yq (mikefarah/yq v4, on GitHub-hosted runners); install it or pass the fields inline."
  spec_tag="$(yq -r 'tag' "$spec_file" 2>&1)" || err "spec '$SPEC' is not valid YAML: $(shown "$spec_tag")"
  [ "$spec_tag" = '!!map' ] || err "spec '$SPEC' must be a mapping of input names to values."
  mapfile -t spec_found < <(yq -r 'keys | .[]' "$spec_file")
  # Every key first: a typo is reported as one, not as whatever conflict comes before it.
  for key in "${spec_found[@]}"; do
    known=false
    for k in "${spec_keys[@]}"; do [ "$k" != "$key" ] || known=true; done
    $known || err "spec '$SPEC' has the unknown key '${key}'. It takes the package's fields (${spec_keys[*]}); the source, arch, version and targets are the step's own inputs."
  done
  for key in "${spec_found[@]}"; do
    tag="$(K="$key" yq -r '.[strenv(K)] | tag' "$spec_file")"
    case "$tag" in
      '!!null') continue ;;
      '!!str'|'!!int'|'!!float'|'!!bool') ;;
      *) err "spec '$SPEC': '${key}' must be a single value, as the input is (a | block for several lines), not a list or a mapping." ;;
    esac
    # yq prints a scalar as it is written in the file, so 0750 stays 0750.
    value="$(rtrim "$(K="$key" yq -r '.[strenv(K)]' "$spec_file")")"
    var="$(spec_var "$key")"
    inline="$(rtrim "${!var:-}")"
    if [ -z "$inline" ]; then
      printf -v "$var" '%s' "$value"
    elif [ "$inline" != "$value" ]; then
      err "'${key}' is '$(shown "$inline")' inline and '$(shown "$value")' in spec '$SPEC'; set it in one place."
    fi
  done
fi

ARTIFACTS_DIR="${ARTIFACTS_DIR:-}"
TAG="${TAG:-}"
BINARY="${BINARY:-}"
ARCH="${ARCH:-}"
DOCS="${DOCS:-}"
VERSION="${VERSION:-}"
DESCRIPTION="${DESCRIPTION:-}"
MAINTAINER="${MAINTAINER:-}"
APP="${APP:-}"
PACKAGE="${PACKAGE:-$APP}"
SECTION="${SECTION:-utils}"
DEPENDS="${DEPENDS:-}"
HOMEPAGE="${HOMEPAGE:-}"
TARGETS="${TARGETS:-}"
INSTALL_PATH="${INSTALL_PATH:-/usr/bin}"
INCLUDE_DOCS="${INCLUDE_DOCS:-true}"
OUTPUT_DIR="${OUTPUT_DIR:?}"
LIBC_DEPENDS="${LIBC_DEPENDS:-true}"
SYSTEMD_UNITS="${SYSTEMD_UNITS:-}"
CONFFILES="${CONFFILES:-}"
FILES="${FILES:-}"
SYSTEM_USER="${SYSTEM_USER:-}"
STATE_DIR="${STATE_DIR:-}"
STATE_DIR_MODE="${STATE_DIR_MODE:-0750}"
PREINST_FRAGMENT="${PREINST_FRAGMENT:-}"
POSTINST_FRAGMENT="${POSTINST_FRAGMENT:-}"
PRERM_FRAGMENT="${PRERM_FRAGMENT:-}"
POSTRM_FRAGMENT="${POSTRM_FRAGMENT:-}"

[ -n "$APP" ] || err "'app' is required (inline or in the spec)."
[ -n "${DESCRIPTION//[[:space:]]/}" ] || err "'description' is required (inline or in the spec)."
[ -n "${MAINTAINER//[[:space:]]/}" ] || err "'maintainer' is required (inline or in the spec)."
case "$INCLUDE_DOCS" in
  true|false) ;;
  *) err "'include-docs' must be true or false, got '$INCLUDE_DOCS'." ;;
esac
[[ "$PACKAGE" =~ ^[a-z0-9][a-z0-9+.-]+$ ]] || err "'$PACKAGE' is not a valid Debian package name."
[[ "$INSTALL_PATH" == /* ]] || err "'install-path' must be absolute, got '$INSTALL_PATH'."
# `..` would climb out of the staging tree and write onto the runner itself.
[[ "/${INSTALL_PATH}/" != */../* ]] || err "'install-path' must not contain '..', got '$INSTALL_PATH'."

case "$LIBC_DEPENDS" in
  true) command -v readelf >/dev/null || err "'libc-depends' needs readelf (binutils); install it or pass libc-depends: false." ;;
  false) ;;
  *) err "'libc-depends' must be true or false, got '$LIBC_DEPENDS'." ;;
esac

# --- Service mode -------------------------------------------------------------------------
# Everything below is validated and resolved once, before any target is built: the files
# and maintainer scripts are the same for every architecture.

# Names end up unquoted-safe inside the generated maintainer scripts, so they are held to
# what adduser accepts for a system account.
name_re='^[a-z_][a-z0-9_-]{0,31}$'
# Paths in the package, and in the generated scripts: absolute, and no character the
# shell or dpkg would read specially.
path_re='^/[A-Za-z0-9._+@/-]+$'
mode_re='^0?[0-7]{3}$'

check_dest() { # what path
  [[ "$2" =~ $path_re ]] || err "$1 '$2' must be an absolute path of letters, digits and ._+@/- only."
  [[ "$2/" != */../* && "$2/" != */./* ]] || err "$1 '$2' must not contain '.' or '..' components."
  [[ "$2" != /DEBIAN && "$2" != /DEBIAN/* ]] || err "$1 '$2' is inside the control area."
}

# A caller path, relative to SOURCE_DIR (the caller's checkout).
resolve_source() { # what path
  local p="$2"
  [[ "$p" == /* ]] || p="${SOURCE_DIR}/${p}"
  [ -f "$p" ] || err "$1 '$2' is not a file (relative paths resolve against '${SOURCE_DIR}')."
  echo "$p"
}

if [ -n "$SYSTEM_USER" ]; then
  [[ "$SYSTEM_USER" =~ $name_re ]] || err "'system-user' '$SYSTEM_USER' is not a valid system user name."
  [ "$SYSTEM_USER" != root ] || err "'system-user' must not be root."
fi
if [ -n "$STATE_DIR" ]; then
  check_dest "'state-dir'" "$STATE_DIR"
  STATE_DIR="${STATE_DIR%/}"
  case "$STATE_DIR" in
    /var/lib/?*|/var/cache/?*|/var/log/?*|/var/spool/?*|/srv/?*) ;;
    *) err "'state-dir' '$STATE_DIR' must be under /var/lib, /var/cache, /var/log, /var/spool or /srv: purge deletes it." ;;
  esac
fi
[[ "$STATE_DIR_MODE" =~ $mode_re ]] || err "'state-dir-mode' '$STATE_DIR_MODE' is not an octal mode like 0750."

# Every packaged path, so two entries (or an entry and the binary) cannot claim one.
declare -A claimed=(["${INSTALL_PATH%/}/${APP}"]=binary)
# Parallel arrays, one entry per extra file: source, destination, mode, owner, conffile.
x_src=() x_dst=() x_mode=() x_owner=() x_conf=()

# Spec lines: <source> <destination> [<mode>] [<owner>:<group>]. A destination ending in
# / takes the source's file name. Blank lines and # comments are skipped.
parse_specs() { # input-name conffile(true|false) text
  local what="$1" conf="$2" line src dst mode owner extra user group
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    [ -n "${line//[[:space:]]/}" ] || continue
    src="" dst="" mode="" owner="" extra=""
    read -r src dst mode owner extra <<<"$line"
    [ -n "$dst" ] || err "'${what}' line '${line}' needs a source and a destination."
    [ -z "$extra" ] || err "'${what}' line '${line}' has more than four fields (paths cannot contain spaces)."
    # The mode may be left out with only an owner given.
    if [ -n "$mode" ] && [ -z "$owner" ] && [[ "$mode" == *:* ]]; then owner="$mode" mode=""; fi
    mode="${mode:-0644}"
    [[ "$mode" =~ $mode_re ]] || err "'${what}' line '${line}': '${mode}' is not an octal mode like 0640."
    if [ -n "$owner" ]; then
      [[ "$owner" == *:* ]] || err "'${what}' line '${line}': write the owner as <user>:<group>."
      user="${owner%%:*}" group="${owner#*:}"
      [[ "$user" =~ $name_re && "$group" =~ $name_re ]] \
        || err "'${what}' line '${line}': '${owner}' is not a valid <user>:<group>."
      # dpkg-deb --root-owner-group packages everything as root; postinst applies the rest.
      [ "$owner" != root:root ] || owner=""
    fi
    [[ "$dst" != */ ]] || dst="${dst}$(basename "$src")"
    check_dest "'${what}' destination" "$dst"
    if [ "$conf" = true ]; then
      [[ "$dst" == /etc/?* ]] || err "'conffiles' destination '${dst}' must be under /etc."
    else
      [[ "$dst" != /etc/* ]] || err "'files' destination '${dst}' is under /etc; list it in 'conffiles' so upgrades keep local edits."
    fi
    [ -z "${claimed[$dst]:-}" ] || err "'${dst}' is packaged twice."
    claimed[$dst]="$what"
    src="$(resolve_source "'${what}' source" "$src")"
    x_src+=("$src")
    x_dst+=("$dst") x_mode+=("$mode") x_owner+=("$owner") x_conf+=("$conf")
  done <<<"$3"
}

parse_specs conffiles true "$CONFFILES"
parse_specs files false "$FILES"

# Units go to /usr/lib/systemd/system, which systemd reads on merged and split /usr alike.
units=() enable_units=()
unit_re='^[A-Za-z0-9:_.-]+(@[A-Za-z0-9:_.-]*)?[.](service|socket|timer|path|target|mount|automount)$'
if [ -n "${SYSTEMD_UNITS//[[:space:]]/}" ]; then
  read -r -a unit_paths <<<"${SYSTEMD_UNITS//[,$'\n']/ }"
  for u in "${unit_paths[@]}"; do
    unit="$(basename "$u")"
    [[ "$unit" =~ $unit_re ]] \
      || err "'systemd-units' entry '${u}' is not a systemd unit file name."
    dst="/usr/lib/systemd/system/${unit}"
    [ -z "${claimed[$dst]:-}" ] || err "'${dst}' is packaged twice."
    claimed[$dst]=systemd-units
    unit_src="$(resolve_source "'systemd-units' entry" "$u")"
    x_src+=("$unit_src")
    x_dst+=("$dst") x_mode+=(0644) x_owner+=("") x_conf+=(false)
    units+=("$unit")
    # A template (name@.service) has no instance to enable; it is only installed.
    [[ "$unit" == *@.* ]] || enable_units+=("$unit")
  done
fi

declare -A fragment=()
for script in preinst postinst prerm postrm; do
  var="${script^^}_FRAGMENT"
  [ -n "${!var}" ] || continue
  fragment_src="$(resolve_source "'${script}-fragment'" "${!var}")"
  fragment[$script]="$(cat "$fragment_src")"
  [ -n "${fragment[$script]//[[:space:]]/}" ] || err "'${script}-fragment' '${!var}' is empty."
done

owned=false
for o in "${x_owner[@]}"; do [ -z "$o" ] || owned=true; done
service=false
if [ "${#units[@]}" -gt 0 ] || [ -n "$SYSTEM_USER" ] || [ -n "$STATE_DIR" ] || $owned \
  || [ "${#fragment[@]}" -gt 0 ]; then
  service=true
fi

# --- Maintainer scripts -------------------------------------------------------------------
# What a hand-written daemon package does (valycheck's packaging/deb): a static system user
# created on configure, the state directory, ownership dpkg cannot record, and systemd
# units enabled on install but not started, restarted on upgrade if they were running,
# stopped and disabled on remove. Purge deletes the state directory; the user stays, as
# Debian policy asks, so files it owned elsewhere are not inherited by the next uid.

script_head() {
  printf '#!/bin/sh\n# Generated by forge actions/deb-from-dist.\nset -e\n\n'
}

# A caller fragment runs inline, with the maintainer script's arguments in $@.
script_fragment() { # name
  [ -n "${fragment[$1]:-}" ] || return 0
  printf '# --- %s fragment (caller) ---\n%s\n# --- end of %s fragment ---\n\n' \
    "$1" "${fragment[$1]}" "$1"
}

gen_preinst() {
  script_head
  script_fragment preinst
  printf 'exit 0\n'
}

# The generated scripts' own $1 and $2: literal on purpose.
# shellcheck disable=SC2016
gen_postinst() {
  local i dst user group
  script_head
  printf 'if [ "$1" = configure ]; then\n'
  if [ -n "$SYSTEM_USER" ]; then
    printf '    if ! getent passwd %s >/dev/null; then\n' "$SYSTEM_USER"
    printf '        adduser --quiet --system --group --home %s --no-create-home %s\n' \
      "${STATE_DIR:-/nonexistent}" "$SYSTEM_USER"
    printf '    fi\n'
  fi
  if [ -n "$STATE_DIR" ]; then
    # The unit's StateDirectory= would make it too, but only at the first start, and the
    # CLI may need it before that.
    printf '    install -d -o %s -g %s -m %s %s\n' \
      "${SYSTEM_USER:-root}" "${SYSTEM_USER:-root}" "$STATE_DIR_MODE" "$STATE_DIR"
  fi
  # On every configure: an upgrade that keeps a locally changed conffile keeps the
  # file's old ownership and mode too.
  for i in "${!x_dst[@]}"; do
    [ -n "${x_owner[$i]}" ] || continue
    dst="${x_dst[$i]}" user="${x_owner[$i]%%:*}" group="${x_owner[$i]#*:}"
    printf '    chown %s:%s %s\n' "$user" "$group" "$dst"
    printf '    chmod %s %s\n' "${x_mode[$i]}" "$dst"
  done
  printf '    :\nfi\n\n'
  script_fragment postinst
  if [ "${#units[@]}" -gt 0 ]; then
    printf 'if [ "$1" = configure ] && [ -d /run/systemd/system ]; then\n'
    printf '    systemctl daemon-reload >/dev/null 2>&1 || true\n'
    if [ "${#enable_units[@]}" -gt 0 ]; then
      # Enabled but not started on a fresh install, so the admin can review /etc first.
      # $2 is the version being upgraded from: restart only what was running.
      printf '    systemctl enable %s >/dev/null 2>&1 || true\n' "${enable_units[*]}"
      printf '    if [ -n "$2" ]; then\n'
      printf '        systemctl try-restart %s >/dev/null 2>&1 || true\n' "${enable_units[*]}"
      printf '    fi\n'
    fi
    printf 'fi\n\n'
  fi
  printf 'exit 0\n'
}

# The generated scripts' own $1 and $2: literal on purpose.
# shellcheck disable=SC2016
gen_prerm() {
  script_head
  script_fragment prerm
  if [ "${#enable_units[@]}" -gt 0 ]; then
    printf 'case "$1" in\n'
    printf 'remove|deconfigure)\n'
    printf '    if [ -d /run/systemd/system ]; then\n'
    printf '        systemctl stop %s >/dev/null 2>&1 || true\n' "${enable_units[*]}"
    printf '        systemctl disable %s >/dev/null 2>&1 || true\n' "${enable_units[*]}"
    printf '    fi\n'
    printf '    ;;\nesac\n\n'
  fi
  printf 'exit 0\n'
}

# The generated scripts' own $1 and $2: literal on purpose.
# shellcheck disable=SC2016
gen_postrm() {
  script_head
  if [ "${#units[@]}" -gt 0 ]; then
    printf 'case "$1" in\n'
    printf 'remove|purge)\n'
    printf '    if [ -d /run/systemd/system ]; then\n'
    printf '        systemctl daemon-reload >/dev/null 2>&1 || true\n'
    printf '    fi\n'
    printf '    ;;\nesac\n\n'
  fi
  script_fragment postrm
  if [ -n "$STATE_DIR" ]; then
    printf 'if [ "$1" = purge ]; then\n    rm -rf %s\nfi\n\n' "$STATE_DIR"
  fi
  printf 'exit 0\n'
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# --- Source -------------------------------------------------------------------------------
sources=0
for s in "$ARTIFACTS_DIR" "$TAG" "$BINARY"; do
  [ -z "$s" ] || sources=$((sources + 1))
done
if [ "$sources" -gt 1 ]; then
  err "pass one of 'artifacts-dir', 'tag' or 'binary', not more."
fi
if [ -z "$BINARY" ]; then
  [ -z "$ARCH" ] || err "'arch' applies only with 'binary'; the tarballs' triples give the architecture."
  [ -z "${DOCS//[[:space:]]/}" ] || err "'docs' applies only with 'binary'; a tarball brings its own LICENSE* and README*."
fi
src=""
if [ -n "$BINARY" ]; then
  # A binary the caller built itself (CI's `cargo build`): nothing to download, unpack or
  # check against a .sha256, and no triple in a file name to read the architecture from.
  [ -n "$VERSION" ] || err "'version' is required with 'binary'."
  [ -n "$ARCH" ] || err "'arch' is required with 'binary' (amd64, arm64, or the binary's target triple)."
  [ -z "${TARGETS//[[:space:]]/}" ] || err "'targets' selects dist tarballs; with 'binary' pass 'arch'."
  binary_src="$(resolve_source "'binary'" "$BINARY")"
  doc_srcs=()
  if [ -n "${DOCS//[[:space:]]/}" ]; then
    [ "$INCLUDE_DOCS" = "true" ] || err "'docs' is set but 'include-docs' is false."
    read -r -a doc_paths <<<"${DOCS//[,$'\n']/ }"
    for d in "${doc_paths[@]}"; do
      doc_srcs+=("$(resolve_source "'docs' entry" "$d")")
    done
  else
    # What dist puts in its archives, so CI's package has the docs the release's has.
    for d in "${SOURCE_DIR}"/LICENSE* "${SOURCE_DIR}"/README*; do
      [ ! -f "$d" ] || doc_srcs+=("$d")
    done
  fi
elif [ -n "$ARTIFACTS_DIR" ]; then
  [ -d "$ARTIFACTS_DIR" ] || err "artifacts-dir '$ARTIFACTS_DIR' does not exist."
  [ -n "$VERSION" ] || err "'version' is required with 'artifacts-dir'."
  src="$ARTIFACTS_DIR"
elif [ -n "$TAG" ]; then
  : "${REPOSITORY:?}"
  VERSION="${VERSION:-$TAG}"
  src="${work}/download"
  echo "Downloading ${APP} linux-gnu tarballs from ${REPOSITORY}@${TAG}" >&2
  gh release download "$TAG" --repo "$REPOSITORY" --dir "$src" \
    --pattern "${APP}-*-unknown-linux-gnu.tar.gz" \
    --pattern "${APP}-*-unknown-linux-gnu.tar.gz.sha256"
else
  err "pass 'artifacts-dir' (dist publish job), 'tag' (existing release) or 'binary' (a local build)."
fi

VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9][A-Za-z0-9.+~-]*$ ]] || err "'$VERSION' is not a valid Debian version."

# --- Targets ------------------------------------------------------------------------------
targets=()
if [ -n "$BINARY" ]; then
  # One package; 'arch' stands where a tarball's triple would.
  case "$ARCH" in
    amd64) targets=(x86_64-unknown-linux-gnu) ;;
    arm64) targets=(aarch64-unknown-linux-gnu) ;;
    *) targets=("$ARCH") ;;
  esac
elif [ -n "${TARGETS//[[:space:]]/}" ]; then
  read -r -a targets <<<"${TARGETS//[,$'\n']/ }"
else
  shopt -s nullglob
  for tarball in "${src}/${APP}"-*-unknown-linux-gnu.tar.gz; do
    triple="$(basename "$tarball" .tar.gz)"
    targets+=("${triple#"${APP}-"}")
  done
  shopt -u nullglob
  [ "${#targets[@]}" -gt 0 ] || err "no ${APP}-*-unknown-linux-gnu.tar.gz in ${src}."
fi

deb_arch() {
  # Only glibc linux: the apt repository serves Debian and Ubuntu. Anything else is a
  # caller mistake to surface, not a triple to guess an architecture for.
  case "$1" in
    x86_64-unknown-linux-gnu) echo amd64 ;;
    aarch64-unknown-linux-gnu) echo arm64 ;;
    *)
      [ -z "$BINARY" ] || err "unsupported 'arch' '$1' (supported: amd64, arm64, x86_64-unknown-linux-gnu, aarch64-unknown-linux-gnu)."
      err "cannot map target '$1' to a Debian architecture (supported: x86_64-unknown-linux-gnu, aarch64-unknown-linux-gnu)."
      ;;
  esac
}

# Map every target before building anything, so a bad triple fails fast and alone.
declare -A arch_of=()
for triple in "${targets[@]}"; do
  arch_of[$triple]="$(deb_arch "$triple")"
done

# Debian's extended description: continuation lines start with a space, blank ones are " .".
control_description() {
  local first=true line description="$DESCRIPTION"
  # A YAML `|` block ends in a newline, which would otherwise become a trailing " .".
  while [[ "$description" == *$'\n' ]]; do description="${description%$'\n'}"; done
  while IFS= read -r line || [ -n "$line" ]; do
    if $first; then
      printf 'Description: %s\n' "$line"
      first=false
    elif [ -z "${line//[[:space:]]/}" ]; then
      printf ' .\n'
    else
      printf ' %s\n' "$line"
    fi
  done <<<"$description"
}

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"

for triple in "${targets[@]}"; do
  arch="${arch_of[$triple]}"
  if [ -n "$BINARY" ]; then
    binary="$binary_src"
    doc_files=("${doc_srcs[@]}")
  else
    tarball="${src}/${APP}-${triple}.tar.gz"
    [ -f "$tarball" ] || err "missing ${tarball}."
    [ -f "${tarball}.sha256" ] || err "missing checksum ${tarball}.sha256."

    expected="$(awk 'NF { print $1; exit }' "${tarball}.sha256")"
    actual="$(sha256sum "$tarball" | awk '{ print $1 }')"
    [ "$expected" = "$actual" ] \
      || err "checksum mismatch for $(basename "$tarball"): expected ${expected}, got ${actual}."

    unpacked="${work}/unpack-${triple}"
    mkdir -p "$unpacked"
    tar -xzf "$tarball" -C "$unpacked"
    root="${unpacked}/${APP}-${triple}"
    [ -f "${root}/${APP}" ] || err "$(basename "$tarball") has no ${APP}-${triple}/${APP} binary."
    # `install` follows symlinks, so a link in the archive would package whatever runner
    # file it points at. dist archives contain none; refuse any.
    if [ -n "$(find "$unpacked" -type l -print -quit)" ]; then
      err "$(basename "$tarball") contains symbolic links; refusing to package it."
    fi
    binary="${root}/${APP}"
    doc_files=("${root}"/LICENSE* "${root}"/README*)
  fi

  stage="${work}/stage-${triple}"
  install -d -m 0755 "$stage" "${stage}/DEBIAN" "${stage}${INSTALL_PATH}"
  install -m 0755 "$binary" "${stage}${INSTALL_PATH}/${APP}"

  if [ "$INCLUDE_DOCS" = "true" ]; then
    docs="${stage}/usr/share/doc/${PACKAGE}"
    for f in "${doc_files[@]}"; do
      [ -f "$f" ] || continue
      install -d -m 0755 "$docs"
      install -m 0644 "$f" "${docs}/$(basename "$f")"
    done
  fi

  for i in "${!x_dst[@]}"; do
    install -d -m 0755 "${stage}$(dirname "${x_dst[$i]}")"
    install -m "${x_mode[$i]}" "${x_src[$i]}" "${stage}${x_dst[$i]}"
  done
  conffiles=()
  for i in "${!x_dst[@]}"; do
    [ "${x_conf[$i]}" = true ] && conffiles+=("${x_dst[$i]}")
  done
  [ "${#conffiles[@]}" -eq 0 ] || printf '%s\n' "${conffiles[@]}" >"${stage}/DEBIAN/conffiles"

  if $service; then
    gen_postinst >"${stage}/DEBIAN/postinst"
    gen_prerm >"${stage}/DEBIAN/prerm"
    gen_postrm >"${stage}/DEBIAN/postrm"
    [ -z "${fragment[preinst]:-}" ] || gen_preinst >"${stage}/DEBIAN/preinst"
    for f in "${stage}"/DEBIAN/{preinst,postinst,prerm,postrm}; do
      [ -f "$f" ] || continue
      chmod 0755 "$f"
      sh -n "$f" || err "the generated $(basename "$f") is not valid sh (check the fragment)."
    done
  fi

  # Depends on the newest GLIBC_ symbol version the binary uses; readelf reads any
  # architecture's ELF. A static binary has none, and a caller that names libc6 itself
  # keeps its own constraint.
  deps=()
  libc_re='(^|[[:space:],|])libc6([[:space:](,|:]|$)'
  adduser_re='(^|[[:space:],|])adduser([[:space:](,|:]|$)'
  if [ "$LIBC_DEPENDS" = true ] && ! [[ "$DEPENDS" =~ $libc_re ]]; then
    glibc="$(readelf --version-info "$binary" 2>/dev/null \
      | grep -oE 'GLIBC_[0-9]+(\.[0-9]+)*' | sed 's/^GLIBC_//' | sort -uV | tail -n 1 || true)"
    [ -z "$glibc" ] || deps+=("libc6 (>= ${glibc})")
  fi
  if [ -n "$SYSTEM_USER" ] && ! [[ "$DEPENDS" =~ $adduser_re ]]; then
    deps+=(adduser)
  fi
  [ -z "${DEPENDS//[[:space:]]/}" ] || deps+=("$DEPENDS")
  depends="$(printf '%s, ' "${deps[@]}")"
  depends="${depends%, }"

  installed_size="$(du -sk --exclude=DEBIAN "$stage" | awk '{ print $1 }')"
  {
    printf 'Package: %s\n' "$PACKAGE"
    printf 'Version: %s\n' "$VERSION"
    printf 'Architecture: %s\n' "$arch"
    printf 'Maintainer: %s\n' "$MAINTAINER"
    printf 'Installed-Size: %s\n' "$installed_size"
    [ -n "$depends" ] && printf 'Depends: %s\n' "$depends"
    printf 'Section: %s\n' "$SECTION"
    printf 'Priority: optional\n'
    [ -n "$HOMEPAGE" ] && printf 'Homepage: %s\n' "$HOMEPAGE"
    control_description
  } >"${stage}/DEBIAN/control"

  deb="${OUTPUT_DIR}/${PACKAGE}_${VERSION}_${arch}.deb"
  dpkg-deb --root-owner-group --build "$stage" "$deb" >&2
  echo "$deb"
done
