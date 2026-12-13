# observability-stack-demo

A small, self-contained observability stack that runs locally with Docker Compose. A demo service emits metrics, logs and traces over OpenTelemetry; Grafana Alloy normalizes them; Prometheus, Loki and Tempo store them; Grafana shows them with working links between the three signals. Two alert rules are included and can be triggered on demand.

It is a cleaned-up, generic version of a stack I run on Docker Swarm. Nothing here depends on that environment.

## Architecture

```
                         OTLP (metrics: delta, traces)
  demo-api  ---------------------------------------------->  Alloy  ----traces---->  Tempo
     |  \                                                       |  \
     |   \-- JSON logs on stdout --> Docker socket --> Alloy ---+---+--logs------->  Loki
     |                                                          |
  Traefik --- /metrics ---> Prometheus <---- remote_write ------+   (delta -> cumulative)
     ^                          |
     |                          +--> Alertmanager --> webhook
  client                        |
                            Grafana  (Prometheus, Loki, Tempo datasources, 3 dashboards)
```

| Component | Role |
|---|---|
| `demo-api` | Node/TypeScript service with manual OpenTelemetry instrumentation. Endpoints: `/api/orders` (fast), `/api/slow` (1.5 to 3 s), `/api/flaky` (returns 500 with probability `FLAKY_ERROR_RATE`). |
| Traefik | Entry point for traffic and the source of the edge metrics used by the alerts. |
| Alloy | OTLP receiver, delta-to-cumulative conversion, log collection and parsing, trace forwarding. |
| Prometheus | Metrics storage, scraping, alert rules. Also accepts remote write from Alloy. |
| Loki | Log storage with structured metadata (schema v13). |
| Tempo | Trace storage on the local filesystem. |
| Alertmanager | Routes alerts to a webhook. |
| Grafana | Provisioned datasources and dashboards. |

### How the signals are tied together

- **One service identity.** The label `service_name` is `demo-api` in every signal. The app sets the OTel resource `service.name`; Alloy copies it onto each metric datapoint as `service_name`; Alloy takes the same value for logs from the Compose service label; a Prometheus `metric_relabel` rule derives it from Traefik's `demo-api@docker` service name.
- **Delta to cumulative.** The app exports delta temporality. Prometheus remote write needs cumulative series, so `otelcol.processor.deltatocumulative` sits between the OTLP receiver and the Prometheus exporter. The transform that adds `service_name` runs first so the label is part of each stream's identity. Alloy keeps this state in memory, so restarting Alloy resets the counters.
- **Log to trace.** Alloy parses each JSON log line and stores `trace_id` and `span_id` as Loki structured metadata, not as labels, to avoid high cardinality. The Loki datasource has a derived field that opens the trace in Tempo.
- **Trace to log.** The Tempo datasource runs `{service_name="..."} | trace_id="..."` against Loki.
- **Metric to log.** Panels in the dashboards carry data links that open Grafana Explore on Loki for the `service_name` of the clicked series.

## Run it

Requirements: Docker with the Compose plugin. The log pipeline reads the Docker socket, so run it on a Linux host or Docker Desktop.

```sh
cp .env.example .env     # optional; every value has a default
docker compose up -d --build
```

| URL | What |
|---|---|
| http://127.0.0.1:3000 | Grafana (user `admin`, password from `GRAFANA_ADMIN_PASSWORD`) |
| http://127.0.0.1:8080 | The demo API through Traefik |
| http://127.0.0.1:9090 | Prometheus |
| http://127.0.0.1:9093 | Alertmanager |
| http://127.0.0.1:12345 | Alloy UI |

Dashboards (folder "demo"): Traffic Overview, Service Deep Dive, Logs and Trace Correlation.

Stop with `docker compose down`, or `make clean` to remove the volumes as well.

## Trigger the alerts

`scripts/load.sh [normal|slow|error] [seconds]` sends traffic through Traefik. Each mode stays above the minimum-traffic threshold of the alerts.

```sh
./scripts/load.sh normal 60    # baseline traffic
./scripts/load.sh slow 150     # mixes fast requests with the slow endpoint
./scripts/load.sh error 150    # drives the flaky endpoint
```

Watch http://127.0.0.1:9090/alerts. Expect about two to three minutes: the rules use a 2 minute window and `for: 1m` so a demo does not take long.

| Alert | Fires when | Severity |
|---|---|---|
| `HighLatencyP95ToMedianRatio` | per `service_name`, P95 is more than 4 times the median, and traffic is at least 0.5 req/s | warning |
| `High5xxRate` | per `service_name`, 5xx responses exceed 5 percent of requests, and traffic is at least 0.5 req/s | critical |
| `ScrapeTargetDown` | a core scrape target is down for 1 minute | warning |

Once an alert is firing, open the Traffic Overview dashboard, follow the data link on the affected service to Loki, then open a `trace_id` from a log line in Tempo.

The webhook target comes from `ALERT_WEBHOOK_URL`. The default points at a `.invalid` host, so alerts are visible in Alertmanager but are not delivered; Alertmanager logs retry errors for that reason. Set a real URL in `.env` to receive them. Alertmanager does not expand environment variables, so `alertmanager/entrypoint.sh` writes the value to a file that the config reads through `url_file`.

## Validate the configuration

```sh
./scripts/validate.sh
```

Runs, in containers: `promtool check config`, `promtool check rules`, `promtool test rules` (unit tests for both alerts, including the low-traffic guard), `alloy validate` and `alloy fmt`, Loki and Tempo config verification, `amtool check-config`, `docker compose config`, and a JSON check of the dashboards. The same script runs in `.github/workflows/validate.yml`.

## Limitations

- **Coarse buckets make the ratio jump.** The alert uses Traefik's histogram with its default buckets (0.1, 0.3, 1.2 and 5 s). `histogram_quantile` interpolates inside a bucket, so P95 and the median move in steps, and when both fall in the same bucket the ratio is fixed by the interpolation (1.9 in the first bucket, lower in later ones). The alert is a coarse signal for a latency tail, not a precise measurement. The application histogram (`http_server_request_duration_seconds`) has finer buckets and is used in the Service Deep Dive dashboard; switching the alert to it is a reasonable next step.
- **Alloy needs the experimental stability level** (`--stability.level=experimental`) because `otelcol.processor.deltatocumulative` is not yet stable in the pinned version.
- **Single node, no durability.** One replica of everything, local filesystem storage, 7 day Prometheus retention. Tempo runs as root so a fresh named volume is writable.
- **Log collection is opt-in.** Only containers with the label `observability.logs=true` are collected. Alloy mounts the Docker socket read-only, which is still a privileged mount.
- **Resource attributes are minimal.** Only `service.name` is promoted to a label. There is no span-metrics generator, so the Tempo service graph is not enabled.
- **Demo defaults.** Credentials in `.env.example` are placeholders and ports are bound to localhost. Do not expose this stack as is.

## Layout

```
app/            demo-api service and Dockerfile
alloy/          OTLP, metrics and log pipelines
prometheus/     scrape config, alert rules, rule unit tests
alertmanager/   routing and webhook wrapper
loki/ tempo/    storage configs
grafana/        provisioned datasources and dashboards
scripts/        validate.sh, load.sh
compose.yaml    the whole stack
```
