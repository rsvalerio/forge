#!/usr/bin/env bash
# Run a locally built image and require it to come up healthy.
#
# Configured through the environment (see action.yml for the meaning of each):
#   IMAGE  PORT  HEALTH_PATH  HEALTH_TIMEOUT  RUN_ARGS  CHECKS  LOG_LINES
#
# Needs docker and curl. The container is removed on exit; on failure its log is printed.
set -euo pipefail

err() { echo "::error::image-smoke: $*" >&2; exit 1; }
step() { echo "==> $*"; }

IMAGE="${IMAGE:?IMAGE is required}"
PORT="${PORT:-}"
HEALTH_PATH="${HEALTH_PATH:-/healthz}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"
RUN_ARGS="${RUN_ARGS:-}"
CHECKS="${CHECKS:-}"
LOG_LINES="${LOG_LINES:-200}"

[[ "$HEALTH_TIMEOUT" =~ ^[0-9]+$ ]] || err "health-timeout must be a number of seconds, got '$HEALTH_TIMEOUT'"
[[ -z "$PORT" || "$PORT" =~ ^[0-9]+$ ]] || err "port must be a number, got '$PORT'"

CONTAINER="image-smoke-$$"
HEALTH_URL=""
args=(--detach --name "$CONTAINER")
if [ -n "$PORT" ]; then
  args+=(--publish "127.0.0.1:${PORT}:${PORT}")
  HEALTH_URL="http://127.0.0.1:${PORT}${HEALTH_PATH}"
fi
while IFS= read -r line; do
  [ -n "${line//[[:space:]]/}" ] && args+=("$line")
done <<<"$RUN_ARGS"

ok=false
finish() {
  if [ "$ok" != true ] && docker inspect "$CONTAINER" >/dev/null 2>&1; then
    echo "::group::container log (last $LOG_LINES lines)"
    docker logs --tail "$LOG_LINES" "$CONTAINER" 2>&1 || true
    echo "::endgroup::"
  fi
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
}
trap finish EXIT

step "docker run $IMAGE"
docker run "${args[@]}" "$IMAGE" >/dev/null

has_healthcheck=false
[ "$(docker inspect -f '{{if .Config.Healthcheck}}yes{{end}}' "$IMAGE")" = yes ] && has_healthcheck=true

step "waiting up to ${HEALTH_TIMEOUT}s for it to be healthy"
deadline=$((SECONDS + HEALTH_TIMEOUT))
while :; do
  state="$(docker inspect -f '{{.State.Status}}' "$CONTAINER")"
  [ "$state" = running ] || err "the container is $state (exit code $(docker inspect -f '{{.State.ExitCode}}' "$CONTAINER"))"
  healthy=true
  if [ "$has_healthcheck" = true ]; then
    health="$(docker inspect -f '{{.State.Health.Status}}' "$CONTAINER")"
    [ "$health" = unhealthy ] && err "Docker's HEALTHCHECK reports the container unhealthy"
    [ "$health" = healthy ] || healthy=false
  fi
  if [ "$healthy" = true ] && [ -n "$HEALTH_URL" ]; then
    curl -fsS -o /dev/null --max-time 5 "$HEALTH_URL" 2>/dev/null || healthy=false
  fi
  [ "$healthy" = true ] && break
  [ "$SECONDS" -lt "$deadline" ] || err "not healthy after ${HEALTH_TIMEOUT}s (HEALTHCHECK: ${health:-none}, health URL: ${HEALTH_URL:-none})"
  sleep 1
done
[ -n "$HEALTH_URL" ] && echo "$HEALTH_URL: $(curl -fsS --max-time 5 "$HEALTH_URL")"

if [ -n "$CHECKS" ]; then
  step "checks"
  IMAGE="$IMAGE" CONTAINER="$CONTAINER" HEALTH_URL="$HEALTH_URL" bash -euo pipefail -c "$CHECKS"
fi
ok=true
step "healthy"
