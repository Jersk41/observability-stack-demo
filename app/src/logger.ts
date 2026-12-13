import { trace } from '@opentelemetry/api';

export type Level = 'info' | 'warn' | 'error';

export interface LogFields {
  http_route?: string;
  http_status?: number;
  duration_ms?: number;
  [key: string]: unknown;
}

// Reads the active span so every line emitted inside a request carries its trace and span ids.
export const log = (level: Level, message: string, fields: LogFields = {}): void => {
  const ctx = trace.getActiveSpan()?.spanContext();
  const line = {
    time: new Date().toISOString(),
    level,
    message,
    trace_id: ctx?.traceId,
    span_id: ctx?.spanId,
    ...fields,
  };
  process.stdout.write(JSON.stringify(line) + '\n');
};
