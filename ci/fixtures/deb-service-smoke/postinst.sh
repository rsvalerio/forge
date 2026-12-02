#!/bin/sh
# The fixture's postinst: a system user, the conffile readable by its group only, a
# 0750 state directory holding the file the health URL serves, and the unit enabled on a
# fresh install but not started (an upgrade restarts it if it runs).
set -e

if [ "$1" = configure ]; then
  if ! getent passwd forge-smoke >/dev/null; then
    useradd --system --user-group --home-dir /var/lib/forge-smoke --no-create-home \
      --shell /usr/sbin/nologin forge-smoke
  fi
  chown root:forge-smoke /etc/forge-smoke/forge-smoke.conf
  chmod 640 /etc/forge-smoke/forge-smoke.conf
  install -d -o forge-smoke -g forge-smoke -m 750 /var/lib/forge-smoke
  echo ok >/var/lib/forge-smoke/healthz
  chown forge-smoke:forge-smoke /var/lib/forge-smoke/healthz
  systemctl daemon-reload
  if [ -z "$2" ]; then
    systemctl enable forge-smoke.service
  else
    systemctl try-restart forge-smoke.service
  fi
fi
