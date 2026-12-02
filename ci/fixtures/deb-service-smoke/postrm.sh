#!/bin/sh
# Purge removes the state directory and the user, which the smoke test checks.
set -e

case "$1" in
  remove)
    systemctl daemon-reload || true
    ;;
  purge)
    rm -rf /var/lib/forge-smoke
    if getent passwd forge-smoke >/dev/null; then userdel forge-smoke; fi
    systemctl daemon-reload || true
    ;;
esac
