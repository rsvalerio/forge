#!/bin/sh
# Stop and disable the unit when the package is removed (not on upgrade).
set -e

if [ "$1" = remove ]; then
  systemctl disable --now forge-smoke.service || true
fi
