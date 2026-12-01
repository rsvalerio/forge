#!/usr/bin/env bash
# Take a service .deb through install, start, reload, upgrade and purge on a host that runs
# systemd (a GitHub-hosted Ubuntu runner), the way apt does it to a user's machine.
#
# Configured through the environment (see action.yml for the meaning of each):
#   DEB  PACKAGE  UNIT  SERVICE_USER  EXPECT_PATHS  ENABLED_ON_INSTALL  STARTED_ON_INSTALL
#   VERIFY_UNIT  SETUP  HEALTH_URL  HEALTH_TIMEOUT  CHECKS  RELOAD  UPGRADE  UPGRADE_DEB
#   KEPT_ON_UPGRADE  PURGE  PURGED_PATHS  JOURNAL_LINES
#
# Needs passwordless sudo, apt-get, systemctl, systemd-analyze and curl. Writes
# unit-path to GITHUB_OUTPUT when that is set. Any failed check exits non-zero after
# printing the unit's journal.
set -euo pipefail

err() { echo "::error::deb-service-smoke: $*" >&2; exit 1; }
step() { echo "==> $*"; }
is_true() {
  case "$1" in
    true) return 0 ;;
    false) return 1 ;;
    *) err "expected 'true' or 'false', got '$1'" ;;
  esac
}
# Non-blank, non-comment lines of a multi-line input.
entries() { grep -Ev '^[[:space:]]*(#|$)' <<<"$1" || true; }

DEB="${DEB:-}"
PACKAGE="${PACKAGE:-}"
UNIT="${UNIT:-}"
SERVICE_USER="${SERVICE_USER:-}"
EXPECT_PATHS="${EXPECT_PATHS:-}"
ENABLED_ON_INSTALL="${ENABLED_ON_INSTALL:-true}"
STARTED_ON_INSTALL="${STARTED_ON_INSTALL:-false}"
VERIFY_UNIT="${VERIFY_UNIT:-true}"
SETUP="${SETUP:-}"
HEALTH_URL="${HEALTH_URL:-}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"
CHECKS="${CHECKS:-}"
RELOAD="${RELOAD:-true}"
UPGRADE="${UPGRADE:-true}"
UPGRADE_DEB="${UPGRADE_DEB:-}"
KEPT_ON_UPGRADE="${KEPT_ON_UPGRADE:-}"
PURGE="${PURGE:-true}"
PURGED_PATHS="${PURGED_PATHS:-}"
JOURNAL_LINES="${JOURNAL_LINES:-200}"

# --- Inputs ---------------------------------------------------------------------------------
[ -n "$DEB" ] || err "'deb' is required."
[ -f "$DEB" ] || err "no .deb at '$DEB'."
# apt-get installs a local file only from a path with a slash in it.
DEB="$(realpath "$DEB")"
if [ -n "$UPGRADE_DEB" ]; then
  [ -f "$UPGRADE_DEB" ] || err "no .deb at upgrade-deb '$UPGRADE_DEB'."
  UPGRADE_DEB="$(realpath "$UPGRADE_DEB")"
fi
[[ "$HEALTH_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || err "'health-timeout' must be a positive number of seconds, got '$HEALTH_TIMEOUT'."
[[ "$JOURNAL_LINES" =~ ^[0-9]+$ ]] || err "'journal-lines' must be a number, got '$JOURNAL_LINES'."
for flag in "$ENABLED_ON_INSTALL" "$STARTED_ON_INSTALL" "$VERIFY_UNIT" "$RELOAD" "$UPGRADE" "$PURGE"; do
  is_true "$flag" || true
done
# Every expectation line is parsed before anything is installed, so a typo fails fast.
while read -r path owner mode extra; do
  [ -n "$path" ] || continue
  [[ "$path" == /* && "$owner" == ?*:?* && "$mode" =~ ^[0-7]{3,4}$ && -z "$extra" ]] \
    || err "'paths' line '$path $owner $mode $extra' is not '<absolute path> <owner>:<group> <mode>'."
done < <(entries "$EXPECT_PATHS")

if [ -z "$PACKAGE" ]; then
  PACKAGE="$(dpkg-deb -f "$DEB" Package)"
fi
UNIT="${UNIT:-$PACKAGE}"
[[ "$UNIT" == *.* ]] || UNIT="${UNIT}.service"
if [ -n "$UPGRADE_DEB" ]; then
  upgrade_package="$(dpkg-deb -f "$UPGRADE_DEB" Package)"
  [ "$upgrade_package" = "$PACKAGE" ] || err "upgrade-deb is package '$upgrade_package', not '$PACKAGE'."
fi
[ -d /run/systemd/system ] || err "this host does not run systemd (no /run/systemd/system); use a VM runner, not a container."
export DEB PACKAGE UNIT HEALTH_URL

# Only this run's entries: a runner reused for a second call would otherwise show the
# first call's log as if it were this one's.
started_at="$(date +%s)"
journal() {
  echo "--- journal of ${UNIT} since this run began (last ${JOURNAL_LINES} lines) ---"
  systemctl status "$UNIT" --no-pager --full --lines=0 2>&1 || true
  sudo journalctl -u "$UNIT" --since "@${started_at}" --no-pager -n "$JOURNAL_LINES" 2>&1 || true
}
on_exit() {
  local status=$?
  if [ "$status" -ne 0 ]; then journal; fi
}
trap on_exit EXIT

hook() {
  local name="$1" commands="$2" script
  [ -n "${commands//[[:space:]]/}" ] || return 0
  step "Running ${name}"
  script="$(mktemp)"
  printf '%s\n' "$commands" >"$script"
  bash -euo pipefail "$script" || { rm -f "$script"; err "${name} failed."; }
  rm -f "$script"
}

check_paths() {
  local path owner mode got
  while read -r path owner mode; do
    [ -n "$path" ] || continue
    got="$(sudo stat -c '%U:%G %a' "$path" 2>/dev/null)" || err "$path does not exist ($1)."
    # stat prints no leading zero; 0750 and 750 mean the same mode.
    mode="$((8#$mode))"
    [ "$got" = "$owner $(printf '%o' "$mode")" ] \
      || err "$path is '$got', expected '$owner $(printf '%o' "$mode")' ($1)."
    echo "$path: $got"
  done < <(entries "$EXPECT_PATHS")
}

# Active, and the health URL answering, within HEALTH_TIMEOUT. A unit that fails while
# we wait fails at once instead of running the clock out.
wait_healthy() {
  local deadline=$((SECONDS + HEALTH_TIMEOUT))
  while :; do
    if systemctl is-failed --quiet "$UNIT"; then
      err "$UNIT failed ($1)."
    fi
    if systemctl is-active --quiet "$UNIT" \
      && { [ -z "$HEALTH_URL" ] || curl -fsS --max-time 5 -o /dev/null "$HEALTH_URL" 2>/dev/null; }; then
      break
    fi
    [ "$SECONDS" -lt "$deadline" ] \
      || err "$UNIT not active${HEALTH_URL:+ with $HEALTH_URL answering} within ${HEALTH_TIMEOUT}s ($1)."
    sleep 1
  done
  if [ -n "$HEALTH_URL" ]; then
    local body
    body="$(curl -fsS --max-time 5 "$HEALTH_URL")" || err "$HEALTH_URL stopped answering ($1)."
    echo "$HEALTH_URL answers ($1): ${body:0:500}"
  else
    echo "$UNIT is active ($1)."
  fi
}

apt_install() {
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

# --- Install --------------------------------------------------------------------------------
if dpkg-query -W -f='${db:Status-Status}' "$PACKAGE" 2>/dev/null | grep -qx installed; then
  err "$PACKAGE is already installed; the install checks need a fresh install."
fi
step "Installing $DEB"
dpkg-deb --info "$DEB"
apt_install "$DEB" || err "installing $DEB failed."

if [ -n "$SERVICE_USER" ]; then
  step "System user $SERVICE_USER"
  entry="$(getent passwd "$SERVICE_USER")" || err "user '$SERVICE_USER' does not exist after install."
  echo "$entry"
  uid="$(cut -d: -f3 <<<"$entry")"
  [ "$uid" -lt 1000 ] || err "user '$SERVICE_USER' has uid $uid, not a system uid."
fi

step "Paths after install"
check_paths "after install"

step "Unit $UNIT"
unit_path="$(systemctl show -P FragmentPath "$UNIT")"
[ -n "$unit_path" ] || err "systemd does not know $UNIT after install."
echo "$unit_path"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "unit-path=$unit_path" >>"$GITHUB_OUTPUT"
fi
if is_true "$VERIFY_UNIT"; then
  systemd-analyze verify "$unit_path" || err "systemd-analyze verify rejects $unit_path."
fi
enabled="$(systemctl is-enabled "$UNIT" 2>/dev/null || true)"
echo "is-enabled: $enabled"
if is_true "$ENABLED_ON_INSTALL"; then
  [ "$enabled" = enabled ] || err "$UNIT is '$enabled' after install, expected enabled."
else
  [ "$enabled" != enabled ] || err "$UNIT is enabled after install, expected not."
fi
# (A bare `! cmd` would not trip set -e.)
if is_true "$STARTED_ON_INSTALL"; then
  systemctl is-active --quiet "$UNIT" || err "$UNIT is not running after install."
else
  if systemctl is-active --quiet "$UNIT"; then err "$UNIT was started on install."; fi
fi

# --- Start ----------------------------------------------------------------------------------
hook setup "$SETUP"
step "Starting $UNIT"
sudo systemctl start "$UNIT" || err "$UNIT did not start."
wait_healthy "after start"
hook checks "$CHECKS"

# --- Reload ---------------------------------------------------------------------------------
if is_true "$RELOAD"; then
  step "Reloading $UNIT"
  sudo systemctl reload "$UNIT" || err "$UNIT did not reload."
  wait_healthy "after reload"
fi

# --- Upgrade --------------------------------------------------------------------------------
if is_true "$UPGRADE"; then
  if [ -n "$UPGRADE_DEB" ]; then
    step "Upgrading to $UPGRADE_DEB"
    apt_install "$UPGRADE_DEB" || err "upgrading to $UPGRADE_DEB failed."
    want="$(dpkg-deb -f "$UPGRADE_DEB" Version)"
    have="$(dpkg-query -W -f='${Version}' "$PACKAGE")"
    [ "$have" = "$want" ] || err "$PACKAGE is at $have after the upgrade, expected $want."
  else
    step "Reinstalling $DEB over the running service"
    apt_install --reinstall "$DEB" || err "reinstalling $DEB failed."
  fi
  wait_healthy "after upgrade"
  check_paths "after upgrade"
  while read -r path; do
    [ -n "$path" ] || continue
    sudo test -e "$path" || err "$path is gone after the upgrade."
    echo "$path kept"
  done < <(entries "$KEPT_ON_UPGRADE")
fi

# --- Purge ----------------------------------------------------------------------------------
if is_true "$PURGE"; then
  step "Purging $PACKAGE"
  sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y "$PACKAGE" || err "purging $PACKAGE failed."
  if dpkg-query -W -f='${db:Status-Status}' "$PACKAGE" 2>/dev/null | grep -qvx not-installed; then
    err "$PACKAGE is still known to dpkg after purge."
  fi
  if systemctl is-active --quiet "$UNIT"; then err "$UNIT still runs after purge."; fi
  [ ! -e "$unit_path" ] || err "$unit_path is left after purge."
  while read -r path; do
    [ -n "$path" ] || continue
    if sudo test -e "$path"; then err "$path is left after purge."; fi
    echo "$path removed"
  done < <(entries "$PURGED_PATHS")
fi

step "$PACKAGE passed the service smoke test"
