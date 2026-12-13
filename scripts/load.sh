#!/usr/bin/env bash
# Generate traffic through Traefik.
# Usage: scripts/load.sh [normal|slow|error] [duration_seconds]
# Every mode sends well above 2 req/s so the alert minimum-traffic guard is met.
set -u

MODE="${1:-normal}"
DURATION="${2:-120}"
BASE_URL="${BASE_URL:-http://127.0.0.1:8080}"

case "$MODE" in
  normal | slow | error) ;;
  *)
    echo "usage: $0 [normal|slow|error] [duration_seconds]" >&2
    exit 2
    ;;
esac
case "$DURATION" in
  '' | *[!0-9]*)
    echo "duration must be a whole number of seconds" >&2
    exit 2
    ;;
esac

# worker <path> <interval_seconds>: one request, pause, repeat until the deadline.
worker() {
  local path="$1" interval="$2"
  while [ "$SECONDS" -lt "$END" ]; do
    curl -s -o /dev/null --max-time 15 "${BASE_URL}${path}" || true
    sleep "$interval"
  done
}

pids=()
trap 'kill "${pids[@]}" 2>/dev/null; exit 0' INT TERM

if ! curl -s -o /dev/null --max-time 5 "${BASE_URL}/health"; then
  echo "no response from ${BASE_URL}; is the stack up (docker compose up -d --build)?" >&2
  exit 1
fi

END=$((SECONDS + DURATION))
echo "mode=${MODE} duration=${DURATION}s target=${BASE_URL}"

case "$MODE" in
  normal)
    # about 5 req/s of fast traffic, no errors
    for _ in 1 2; do worker "/api/orders" 0.4 & pids+=($!); done
    worker "/api/flaky?fail=0" 0.5 & pids+=($!)
    worker "/" 1 & pids+=($!)
    ;;
  slow)
    # about 5 req/s fast plus several workers on the slow route (each ~2 s per request),
    # so P95 climbs far above the median
    for _ in 1 2; do worker "/api/orders" 0.4 & pids+=($!); done
    for _ in 1 2 3 4; do worker "/api/slow" 0.05 & pids+=($!); done
    ;;
  error)
    # about 6 req/s with roughly a third of the requests forced to 500
    for _ in 1 2; do worker "/api/orders" 0.4 & pids+=($!); done
    for _ in 1 2; do worker "/api/flaky?fail=1" 0.5 & pids+=($!); done
    ;;
esac

wait
echo "done"
