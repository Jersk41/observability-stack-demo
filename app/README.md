# demo-api

Small Node 22 / TypeScript HTTP service that feeds the observability stack.
Plain `node:http`, manual OpenTelemetry instrumentation, no framework.

| Endpoint | Behavior |
| --- | --- |
| `GET /` | service info |
| `GET /health` | liveness, not logged |
| `GET /api/orders` | fast (10-60 ms), child span `db.query` |
| `GET /api/slow` | `SLOW_MIN_MS`..`SLOW_MAX_MS` delay (1500..3000) |
| `GET /api/flaky` | 500 with probability `FLAKY_ERROR_RATE` (0.5); `?fail=1` / `?fail=0` force the outcome |

Telemetry: OTLP/HTTP to `OTEL_EXPORTER_OTLP_ENDPOINT` (traces and metrics, metrics with delta
temporality every `OTEL_METRIC_EXPORT_INTERVAL` ms). Histogram `http.server.request.duration` (s).
Logs are JSON lines on stdout with `trace_id` and `span_id` of the active span.

Run locally: `npm ci && npm run build && node dist/index.js` (listens on `PORT`, default 3000).
