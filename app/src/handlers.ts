import { SpanKind, SpanStatusCode } from '@opentelemetry/api';
import { config } from './config';
import { log } from './logger';
import { tracer } from './telemetry';

export interface Reply {
  status: number;
  body: unknown;
}

export type Handler = (query: URLSearchParams) => Promise<Reply>;

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));
const between = (min: number, max: number) => min + Math.random() * Math.max(0, max - min);

const info: Handler = async () => ({
  status: 200,
  body: {
    service: config.serviceName,
    endpoints: ['/health', '/api/orders', '/api/slow', '/api/flaky'],
  },
});

const health: Handler = async () => ({ status: 200, body: { status: 'ok' } });

const orders: Handler = async () => {
  await tracer.startActiveSpan('db.query', { kind: SpanKind.CLIENT, attributes: { 'db.system': 'demo' } }, async (span) => {
    await sleep(between(10, 60));
    span.end();
  });
  return { status: 200, body: { orders: [{ id: 1, total: 25 }, { id: 2, total: 40 }] } };
};

const slow: Handler = async () => {
  const delay = Math.round(between(config.slowMinMs, config.slowMaxMs));
  await tracer.startActiveSpan('slow.work', async (span) => {
    span.setAttribute('work.delay_ms', delay);
    await sleep(delay);
    span.end();
  });
  log('warn', 'slow request completed', { delay_ms: delay });
  return { status: 200, body: { delay_ms: delay } };
};

const flaky: Handler = async (query) => {
  const force = query.get('fail');
  const fail = force === '1' ? true : force === '0' ? false : Math.random() < config.flakyErrorRate;
  await sleep(between(5, 30));
  if (fail) {
    log('error', 'upstream dependency failed');
    return { status: 500, body: { error: 'upstream dependency failed' } };
  }
  return { status: 200, body: { ok: true } };
};

export const routes: Record<string, Handler> = {
  '/': info,
  '/health': health,
  '/api/orders': orders,
  '/api/slow': slow,
  '/api/flaky': flaky,
};

export const markError = (status: number): { code: SpanStatusCode } | undefined =>
  status >= 500 ? { code: SpanStatusCode.ERROR } : undefined;
