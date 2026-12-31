#!/usr/bin/env bash
# Scan every commit HEAD reaches, so a secret one commit adds and the next removes is found.
# Runs in the repository, which must be checked out with its full history.
set -euo pipefail

err() { echo "::error::secret-scan: $*" >&2; exit 1; }

[ "$(git rev-parse --is-shallow-repository)" = false ] \
  || err "the checkout is shallow; check out with \`fetch-depth: 0\`."

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
status=0
gitleaks git --redact --no-banner --no-color --verbose --log-opts=HEAD 2>&1 | tee "$log" \
  || status=$?
[ "$status" = 0 ] \
  || err "gitleaks exited ${status}. Revoke a real secret; list a false one's fingerprint in" \
    ".gitleaksignore."
# gitleaks also exits 0 when git fails under it.
if grep -q ' ERR ' "$log" || ! grep -qE '(^| )[1-9][0-9]* commits scanned' "$log"; then
  err "gitleaks did not scan the history, see the log."
fi
