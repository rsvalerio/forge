#!/usr/bin/env bash
# Exercises deb-from-dist.sh against a local stand-in for a dist release: a tarball built
# around a real glibc ELF (the runner's own 'true') with its .sha256 sidecar. Covers the
# plain package (unchanged: no maintainer scripts), the libc6 Depends read from the
# binary, service mode (unit, conffiles, extra files, user, state dir, fragments) and
# the generated maintainer scripts run against stubs. Needs dpkg-deb and readelf, no
# network and no root.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(cd "${here}/../.." && pwd)"
script="${here}/deb-from-dist.sh"
fixtures="${repo}/ci/fixtures/deb-from-dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# --- A dist release stand-in ---------------------------------------------------------------
triple=x86_64-unknown-linux-gnu
dist="${work}/dist"
mkdir -p "${dist}/ops-${triple}"
cp "$(type -P true)" "${dist}/ops-${triple}/ops"
echo "license" >"${dist}/ops-${triple}/LICENSE"
echo "readme" >"${dist}/ops-${triple}/README.md"
tar -czf "${dist}/ops-${triple}.tar.gz" -C "$dist" "ops-${triple}"
(cd "$dist" && sha256sum "ops-${triple}.tar.gz" >"ops-${triple}.tar.gz.sha256")
rm -rf "${dist:?}/ops-${triple}"

glibc="$(readelf --version-info "$(type -P true)" | grep -oE 'GLIBC_[0-9]+(\.[0-9]+)*' \
  | sed 's/^GLIBC_//' | sort -uV | tail -n 1)"
[ -n "$glibc" ] || fail "the stand-in binary has no GLIBC_ symbols; cannot test libc6 Depends"

# build NAME [VAR=value ...] -> sets $deb (the built package) and $status; log in $work/NAME.log
build() {
  local name="$1"; shift
  status=0
  deb="$(env -i PATH="$PATH" HOME="$work" ARTIFACTS_DIR="$dist" VERSION=v1.2.3 APP=ops \
    DESCRIPTION="demo" MAINTAINER="forge test <noreply@example.invalid>" \
    OUTPUT_DIR="${work}/out-${name}" SOURCE_DIR="$repo" "$@" \
    "$script" 2>"${work}/${name}.log")" || status=$?
}

expect_ok() { [ "$status" = 0 ] || fail "$1 failed: $(cat "${work}/$1.log")"; }

expect_error() { # name pattern
  [ "$status" != 0 ] || fail "$1 was accepted"
  grep -qF -- "$2" "${work}/$1.log" || fail "$1 failed without '$2': $(cat "${work}/$1.log")"
}

field() { dpkg-deb --field "$deb" "$1"; }
contents() { dpkg-deb --contents "$deb"; }

echo "plain mode: binary and docs, no maintainer scripts, libc6 from the binary"
build plain
expect_ok plain
[ "$(field Depends)" = "libc6 (>= ${glibc})" ] || fail "plain Depends is '$(field Depends)'"
dpkg-deb --control "$deb" "${work}/plain-control"
members="$(find "${work}/plain-control" -mindepth 1 -printf '%f ')"
[ "$members" = "control " ] || fail "plain mode has control members $members"
contents | grep -q ' \./usr/bin/ops$' || fail "plain mode has no /usr/bin/ops"
contents | grep -q ' \./usr/share/doc/ops/LICENSE$' || fail "plain mode has no LICENSE"

echo "libc-depends: false keeps the old control file"
build nolibc LIBC_DEPENDS=false
expect_ok nolibc
[ -z "$(field Depends)" ] || fail "libc-depends false still wrote Depends '$(field Depends)'"

echo "a caller-named libc6 is kept, not duplicated"
build ownlibc DEPENDS="libc6 (>= 2.17), ca-certificates"
expect_ok ownlibc
[ "$(field Depends)" = "libc6 (>= 2.17), ca-certificates" ] || fail "Depends is '$(field Depends)'"

echo "service mode: unit, conffiles, files, user, state dir, fragments"
build service PACKAGE=forge-demo SYSTEM_USER=forge-demo STATE_DIR=/var/lib/forge-demo \
  DEPENDS=ca-certificates \
  SYSTEMD_UNITS=ci/fixtures/deb-from-dist/forge-demo.service \
  CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env  /etc/forge-demo/forge-demo.env  0640
# a comment line, then the secret-bearing one
ci/fixtures/deb-from-dist/forge-demo.toml /etc/forge-demo/forge-demo.toml 0640 root:forge-demo" \
  FILES="ci/fixtures/deb-from-dist/forge-demo.toml /usr/share/doc/forge-demo/forge-demo.toml.example" \
  POSTINST_FRAGMENT=ci/fixtures/deb-from-dist/postinst.sh \
  PRERM_FRAGMENT="${fixtures}/prerm.sh"
expect_ok service
[ "$(basename "$deb")" = forge-demo_1.2.3_amd64.deb ] || fail "service package is $(basename "$deb")"
[ "$(field Depends)" = "libc6 (>= ${glibc}), adduser, ca-certificates" ] \
  || fail "service Depends is '$(field Depends)'"
listing="$(contents)"
for want in \
  '-rwxr-xr-x root/root .* \./usr/bin/ops$' \
  '-rw-r--r-- root/root .* \./usr/lib/systemd/system/forge-demo\.service$' \
  '-rw-r----- root/root .* \./etc/forge-demo/forge-demo\.env$' \
  '-rw-r----- root/root .* \./etc/forge-demo/forge-demo\.toml$' \
  '-rw-r--r-- root/root .* \./usr/share/doc/forge-demo/forge-demo\.toml\.example$' \
  'drwxr-xr-x root/root .* \./etc/forge-demo/$'; do
  grep -qE -- "$want" <<<"$listing" || fail "service package has no entry matching '$want':
$listing"
done
! grep -q 'var/lib' <<<"$listing" || fail "the state dir is created by postinst, not shipped"
ctl="${work}/service-control"
dpkg-deb --control "$deb" "$ctl"
[ "$(cat "${ctl}/conffiles")" = "/etc/forge-demo/forge-demo.env
/etc/forge-demo/forge-demo.toml" ] || fail "conffiles is: $(cat "${ctl}/conffiles")"
[ ! -e "${ctl}/preinst" ] || fail "a preinst was generated without a preinst fragment"
for s in postinst prerm postrm; do
  [ -x "${ctl}/${s}" ] || fail "no executable ${s}"
  sh -n "${ctl}/${s}" || fail "${s} is not valid sh"
  if command -v shellcheck >/dev/null; then
    shellcheck -s sh "${ctl}/${s}" >&2 || fail "${s} fails shellcheck"
  fi
done
grep -q 'forge-demo postinst fragment' "${ctl}/postinst" || fail "the postinst fragment is missing"
grep -q 'forge-demo prerm fragment' "${ctl}/prerm" || fail "the prerm fragment is missing"

echo "the generated maintainer scripts, run against stubs"
mkdir -p "${work}/bin"
for cmd in getent adduser install chown chmod systemctl rm deluser; do
  cat >"${work}/bin/${cmd}" <<EOF
#!/bin/sh
echo "${cmd} \$*" >>"\${CALLS:?}"
[ "${cmd}" != getent ] || [ -z "\${USER_EXISTS:-}" ] || exit 0
[ "${cmd}" != getent ] || exit 2
EOF
  chmod +x "${work}/bin/${cmd}"
done
run() { # script args... -> $calls
  : >"${work}/calls"
  CALLS="${work}/calls" PATH="${work}/bin:/usr/bin:/bin" sh "${ctl}/$1" "${@:2}" >"${work}/run.log" \
    || fail "$* exited non-zero: $(cat "${work}/run.log")"
  calls="$(cat "${work}/calls")"
}
has() { grep -qxF -- "$1" <<<"$calls" || fail "$2: no '$1' in:
$calls"; }
hasnt() { ! grep -qF -- "$1" <<<"$calls" || fail "$2: unexpected '$1' in:
$calls"; }
systemd=false
[ -d /run/systemd/system ] && systemd=true

run postinst configure
has 'adduser --quiet --system --group --home /var/lib/forge-demo --no-create-home forge-demo' "fresh install"
has 'install -d -o forge-demo -g forge-demo -m 0750 /var/lib/forge-demo' "fresh install"
has 'chown root:forge-demo /etc/forge-demo/forge-demo.toml' "fresh install"
has 'chmod 0640 /etc/forge-demo/forge-demo.toml' "fresh install"
hasnt 'forge-demo.env' "fresh install (a root:root conffile keeps its packaged mode)"
grep -q 'forge-demo postinst fragment: configure' "${work}/run.log" || fail "the fragment did not run with \$1"
if $systemd; then
  has 'systemctl daemon-reload' "fresh install"
  has 'systemctl enable forge-demo.service' "fresh install"
fi
hasnt 'try-restart' "fresh install (enabled, not started)"
hasnt 'systemctl start' "fresh install (enabled, not started)"

USER_EXISTS=1 run postinst configure 1.2.2
hasnt 'adduser' "upgrade with the user present"
if $systemd; then has 'systemctl try-restart forge-demo.service' "upgrade"; fi

run prerm upgrade 1.2.4
hasnt 'systemctl' "prerm on upgrade (the new postinst restarts)"
run prerm remove
if $systemd; then
  has 'systemctl stop forge-demo.service' "remove"
  has 'systemctl disable forge-demo.service' "remove"
fi

run postrm remove
hasnt 'rm ' "remove keeps the state dir"
run postrm purge
has 'rm -rf /var/lib/forge-demo' "purge"
hasnt 'deluser' "purge keeps the user"

echo "a template unit is installed but not enabled"
printf '[Service]\nExecStart=/bin/true\n' >"${work}/demo@.service"
build template SYSTEMD_UNITS="${work}/demo@.service"
expect_ok template
dpkg-deb --control "$deb" "${work}/template-control"
grep -q 'daemon-reload' "${work}/template-control/postinst" || fail "no daemon-reload for a template unit"
! grep -q 'enable' "${work}/template-control/postinst" || fail "a template unit was enabled"

echo "a preinst fragment gets its own preinst"
build preinst PREINST_FRAGMENT=ci/fixtures/deb-from-dist/prerm.sh
expect_ok preinst
dpkg-deb --control "$deb" "${work}/preinst-control"
[ -x "${work}/preinst-control/preinst" ] || fail "no preinst"

echo "bad service inputs fail before anything is built"
build e1 CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env /usr/share/forge-demo.env"
expect_error e1 "must be under /etc"
build e2 FILES="ci/fixtures/deb-from-dist/forge-demo.env /etc/forge-demo.env"
expect_error e2 "list it in 'conffiles'"
build e3 CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env /etc/x/../../root/x"
expect_error e3 "must not contain"
build e4 CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env /etc/x 0999"
expect_error e4 "not an octal mode"
build e5 CONFFILES="ci/fixtures/deb-from-dist/missing.env /etc/x"
expect_error e5 "is not a file"
build e6 CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env /etc/x 0640 root"
expect_error e6 "<user>:<group>"
build e7 CONFFILES="ci/fixtures/deb-from-dist/forge-demo.env /etc/x 0640 root:bad;name"
expect_error e7 "not a valid <user>:<group>"
build e8 FILES="ci/fixtures/deb-from-dist/forge-demo.env /usr/bin/ops"
expect_error e8 "packaged twice"
build e9 SYSTEM_USER="Bad User"
expect_error e9 "not a valid system user name"
build e10 STATE_DIR=/usr
expect_error e10 "must be under /var/lib"
build e11 SYSTEMD_UNITS=ci/fixtures/deb-from-dist/forge-demo.env
expect_error e11 "not a systemd unit file name"
# shellcheck disable=SC2016 # the $(id) must reach the script literally
build e12 FILES='ci/fixtures/deb-from-dist/forge-demo.env /opt/$(id)'
expect_error e12 "letters, digits"
printf 'if then\n' >"${work}/broken.sh"
build e13 POSTINST_FRAGMENT="${work}/broken.sh"
expect_error e13 "not valid sh"
for e in e1 e2 e3 e4 e5 e6 e7 e8 e9 e10 e11 e12 e13; do
  [ ! -d "${work}/out-${e}" ] || [ -z "$(ls -A "${work}/out-${e}")" ] || fail "${e} still built a package"
done

echo "ok"
