import { metrics, trace, type Histogram } from '@opentelemetry/api';
import { OTLPMetricExporter, AggregationTemporalityPreference } from '@opentelemetry/exporter-metrics-otlp-http';
import { OTLPTraceExporter } from '@opentelemetry/exporter-trace-otlp-http';
import { resourceFromAttributes } from '@opentelemetry/resources';
import { AggregationType, PeriodicExportingMetricReader } from '@opentelemetry/sdk-metrics';
import { NodeSDK } from '@opentelemetry/sdk-node';
import { ATTR_SERVICE_NAME } from '@opentelemetry/semantic-conventions';
import { config } from './config';

export const REQUEST_DURATION_METRIC = 'http.server.request.duration';

// Finer than Traefik's default buckets so the app histogram resolves the 10-60ms and 1.5-3s modes.
const DURATION_BUCKETS_S = [
  0.005, 0.01, 0.02, 0.03, 0.05, 0.075, 0.1, 0.25, 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 10,
];

// The OTLP exporters read OTEL_EXPORTER_OTLP_ENDPOINT and append /v1/traces and /v1/metrics themselves.
const sdk = new NodeSDK({
  resource: resourceFromAttributes({ [ATTR_SERVICE_NAME]: config.serviceName }),
  traceExporter: new OTLPTraceExporter(),
  metricReaders: [
    new PeriodicExportingMetricReader({
      exporter: new OTLPMetricExporter({ temporalityPreference: AggregationTemporalityPreference.DELTA }),
      exportIntervalMillis: config.metricExportIntervalMs,
    }),
  ],
  views: [
    {
      instrumentName: REQUEST_DURATION_METRIC,
      aggregation: { type: AggregationType.EXPLICIT_BUCKET_HISTOGRAM, options: { boundaries: DURATION_BUCKETS_S } },
    },
  ],
});

export const startTelemetry = (): void => sdk.start();
export const stopTelemetry = (): Promise<void> => sdk.shutdown();

export const tracer = trace.getTracer('demo-api');
// Created lazily: an instrument obtained before sdk.start() binds to the no-op meter and never exports.
let requestDurationInstrument: Histogram | undefined;
export const requestDuration = (): Histogram => {
  requestDurationInstrument ??= metrics.getMeter('demo-api').createHistogram(REQUEST_DURATION_METRIC, {
    unit: 's',
    description: 'Duration of inbound HTTP requests',
  });
  return requestDurationInstrument;
};
