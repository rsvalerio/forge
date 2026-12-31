#!/usr/bin/env bash
# Scan every commit HEAD reaches, so a secret one commit adds and the next removes is found.
# Runs in the repository, which must be checked out with its full history.
set -euo pipefail

err() { echo "::error::secret-scan: $*" >&2; exit 1; }

[ "$(git rev-parse --is-shallow-repository)" = false ] \
  || err "the checkout is shallow; check out with \`fetch-depth: 0\`."

# scan OPTS: gitleaks over the commits and diffs `git log OPTS` gives.
scan() {
  local status=0
  gitleaks git --redact --no-banner --no-color --verbose --log-opts="$1" 2>&1 | tee "$log" \
    || status=$?
  [ "$status" = 0 ] \
    || err "gitleaks exited ${status}. Revoke a real secret; list a false one's fingerprint in" \
      ".gitleaksignore."
  # gitleaks also exits 0 when git fails under it.
  if grep -q ' ERR ' "$log" || ! grep -qE '(^| )[1-9][0-9]* commits scanned' "$log"; then
    err "gitleaks did not scan the history, see the log."
  fi
}

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
# By default `git log` shows no diff for a merge. This one shows what the merge changed beyond
# git's own merge of the two sides, which is a conflict's resolution or an edit.
scan "--remerge-diff HEAD"
# git does not redo a merge of three or more, so scan it against each parent instead.
if [ -n "$(git rev-list --min-parents=3 --max-count=1 HEAD)" ]; then
  scan "--min-parents=3 -m HEAD"
fi
