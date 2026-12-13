const num = (name: string, fallback: number): number => {
  const raw = process.env[name];
  const value = raw === undefined || raw === '' ? NaN : Number(raw);
  return Number.isFinite(value) ? value : fallback;
};

export const config = {
  port: num('PORT', 3000),
  serviceName: process.env.OTEL_SERVICE_NAME || 'demo-api',
  flakyErrorRate: num('FLAKY_ERROR_RATE', 0.5),
  slowMinMs: num('SLOW_MIN_MS', 1500),
  slowMaxMs: num('SLOW_MAX_MS', 3000),
  metricExportIntervalMs: num('OTEL_METRIC_EXPORT_INTERVAL', 5000),
};
