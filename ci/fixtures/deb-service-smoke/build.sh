#!/usr/bin/env bash
# Builds the service package test-self runs actions/deb-service-smoke against: a python3
# http.server under a system user, with a conffile, a state directory and a unit that is
# enabled but not started on install, packaged the way a real service is.
#
#   ci/fixtures/deb-service-smoke/build.sh <version> <output-dir>
#
# Prints the path of the .deb it built.
set -euo pipefail
umask 022

version="${1:?version}"
out="${2:?output directory}"
here="$(cd "$(dirname "$0")" && pwd)"
pkg=forge-smoke

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
# mktemp's 0700 would become the mode the package records for /.
chmod 755 "$stage"

install -d "$stage/DEBIAN" "$stage/etc/$pkg" "$stage/usr/lib/systemd/system"
cat >"$stage/DEBIAN/control" <<EOF
Package: $pkg
Version: $version
Architecture: all
Maintainer: forge test-self <noreply@example.invalid>
Depends: python3
Section: misc
Priority: optional
Description: forge deb-service-smoke fixture
 Built by forge's test-self; never published.
EOF
echo "/etc/$pkg/$pkg.conf" >"$stage/DEBIAN/conffiles"
for script in postinst prerm postrm; do
  install -m 755 "$here/$script.sh" "$stage/DEBIAN/$script"
done
printf '# forge-smoke %s\n' "$version" >"$stage/etc/$pkg/$pkg.conf"
cat >"$stage/usr/lib/systemd/system/$pkg.service" <<EOF
[Unit]
Description=forge deb-service-smoke fixture
After=network.target

[Service]
User=$pkg
Group=$pkg
ExecStart=/usr/bin/python3 -m http.server 18080 --bind 127.0.0.1 --directory /var/lib/$pkg
ExecReload=/usr/bin/true
NoNewPrivileges=yes
ProtectSystem=strict
ReadOnlyPaths=/var/lib/$pkg

[Install]
WantedBy=multi-user.target
EOF

mkdir -p "$out"
deb="$(cd "$out" && pwd)/${pkg}_${version}_all.deb"
dpkg-deb --root-owner-group --build "$stage" "$deb" >&2
echo "$deb"
