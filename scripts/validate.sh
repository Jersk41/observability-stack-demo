#!/usr/bin/env bash
# Static validation of configs and rules, using the same images as compose.yaml.
# A check whose input file is missing is skipped, not failed. Exit is non-zero
# if any executed check fails.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

PROM_IMAGE="prom/prometheus:v3.13.1"
ALLOY_IMAGE="grafana/alloy:v1.17.0"
LOKI_IMAGE="grafana/loki:3.7.0"
TEMPO_IMAGE="grafana/tempo:3.0.2"
AM_IMAGE="prom/alertmanager:v0.33.1"

PASS=0
FAIL=0
SKIP=0

pass() { echo "PASS  $1"; PASS=$((PASS + 1)); }
skip() { echo "SKIP  $1 ($2)"; SKIP=$((SKIP + 1)); }
fail() {
  echo "FAIL  $1"
  [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/        /'
  FAIL=$((FAIL + 1))
}

# check <name> <command...>: run the command, report pass or fail with its output.
check() {
  local name="$1" out
  shift
  if out="$("$@" 2>&1)"; then pass "$name"; else fail "$name" "$out"; fi
}

has_files() { compgen -G "$1" >/dev/null; }

if ! command -v docker >/dev/null 2>&1; then
  echo "docker is required" >&2
  exit 1
fi

# Prometheus
if [ -f prometheus/prometheus.yml ]; then
  check "promtool check config" docker run --rm --entrypoint promtool \
    -v "$ROOT/prometheus:/etc/prometheus:ro" "$PROM_IMAGE" \
    check config /etc/prometheus/prometheus.yml
else
  skip "promtool check config" "prometheus/prometheus.yml missing"
fi

if has_files "prometheus/rules/*.yml"; then
  check "promtool check rules" docker run --rm --entrypoint sh \
    -v "$ROOT/prometheus:/etc/prometheus:ro" "$PROM_IMAGE" \
    -c 'promtool check rules /etc/prometheus/rules/*.yml'
else
  skip "promtool check rules" "no prometheus/rules/*.yml"
fi

if has_files "prometheus/tests/*.test.yml"; then
  check "promtool test rules" docker run --rm --entrypoint sh \
    -v "$ROOT/prometheus:/etc/prometheus:ro" -w /etc/prometheus/tests "$PROM_IMAGE" \
    -c 'promtool test rules *.test.yml'
else
  skip "promtool test rules" "no prometheus/tests/*.test.yml"
fi

# Alloy
alloy_fmt() {
  local formatted
  formatted="$(docker run --rm -v "$ROOT/alloy:/etc/alloy:ro" "$ALLOY_IMAGE" \
    fmt /etc/alloy/config.alloy)" || return 1
  diff <(printf '%s\n' "$formatted") alloy/config.alloy
}

if [ -f alloy/config.alloy ]; then
  check "alloy validate" docker run --rm -v "$ROOT/alloy:/etc/alloy:ro" \
    "$ALLOY_IMAGE" validate --stability.level=experimental /etc/alloy/config.alloy
  check "alloy fmt (no diff)" alloy_fmt
else
  skip "alloy validate" "alloy/config.alloy missing"
  skip "alloy fmt (no diff)" "alloy/config.alloy missing"
fi

# Loki
if [ -f loki/loki-config.yaml ]; then
  check "loki -verify-config" docker run --rm \
    -v "$ROOT/loki/loki-config.yaml:/etc/loki/loki-config.yaml:ro" "$LOKI_IMAGE" \
    -config.file=/etc/loki/loki-config.yaml -verify-config
else
  skip "loki -verify-config" "loki/loki-config.yaml missing"
fi

# Tempo
if [ -f tempo/tempo.yaml ]; then
  check "tempo -config.verify" docker run --rm \
    -v "$ROOT/tempo/tempo.yaml:/etc/tempo/tempo.yaml:ro" "$TEMPO_IMAGE" \
    -config.file=/etc/tempo/tempo.yaml -config.verify=true
else
  skip "tempo -config.verify" "tempo/tempo.yaml missing"
fi

# Alertmanager. The config reads the webhook from url_file, which only exists
# at runtime, so a placeholder file is mounted at the configured path.
amtool_check() {
  local tmp url_file
  tmp="$(mktemp)"
  echo "https://example.invalid/alert-hook" >"$tmp"
  url_file="$(sed -n 's/^[[:space:]]*url_file:[[:space:]]*["'\'']\{0,1\}\([^"'\'' ]*\).*/\1/p' \
    alertmanager/alertmanager.yml | head -n1)"
  local extra=()
  if [ -n "$url_file" ]; then extra=(-v "$tmp:$url_file:ro"); fi
  docker run --rm --entrypoint amtool \
    -v "$ROOT/alertmanager/alertmanager.yml:/etc/alertmanager/alertmanager.yml:ro" \
    "${extra[@]}" "$AM_IMAGE" check-config /etc/alertmanager/alertmanager.yml
  local rc=$?
  rm -f "$tmp"
  return $rc
}

if [ -f alertmanager/alertmanager.yml ]; then
  check "amtool check-config" amtool_check
else
  skip "amtool check-config" "alertmanager/alertmanager.yml missing"
fi

# Compose
if [ -f compose.yaml ]; then
  check "docker compose config" docker compose -f compose.yaml config -q
else
  skip "docker compose config" "compose.yaml missing"
fi

# Grafana dashboards
if has_files "grafana/dashboards/*.json"; then
  dashboards_json() {
    local f
    for f in grafana/dashboards/*.json; do
      python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" || { echo "invalid JSON: $f"; return 1; }
    done
  }
  check "dashboards are valid JSON" dashboards_json
else
  skip "dashboards are valid JSON" "no grafana/dashboards/*.json"
fi

# Shell scripts
for f in scripts/*.sh alertmanager/entrypoint.sh; do
  if [ -f "$f" ]; then
    check "bash -n $f" bash -n "$f"
  else
    skip "bash -n $f" "file missing"
  fi
done

echo
echo "passed=$PASS failed=$FAIL skipped=$SKIP"
[ "$FAIL" -eq 0 ]
