import { createServer, IncomingMessage, ServerResponse } from 'node:http';
import { SpanKind } from '@opentelemetry/api';
import { markError, routes } from './handlers';
import { log } from './logger';
import { requestDuration, tracer } from './telemetry';

const NOT_FOUND_ROUTE = 'NOT_FOUND';

const handle = (req: IncomingMessage, res: ServerResponse): void => {
  const method = req.method || 'GET';
  const url = new URL(req.url || '/', 'http://localhost');
  const handler = method === 'GET' ? routes[url.pathname] : undefined;
  // Route is the registered path, never the raw URL, to keep metric cardinality bounded.
  const route = handler ? url.pathname : NOT_FOUND_ROUTE;
  const started = process.hrtime.bigint();

  tracer.startActiveSpan(
    `${method} ${route}`,
    { kind: SpanKind.SERVER, attributes: { 'http.request.method': method, 'http.route': route, 'url.path': url.pathname } },
    async (span) => {
      let status = 500;
      try {
        const reply = handler ? await handler(url.searchParams) : { status: 404, body: { error: 'not found' } };
        status = reply.status;
        const payload = JSON.stringify(reply.body);
        res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) });
        res.end(payload);
      } catch (err) {
        span.recordException(err as Error);
        res.writeHead(500, { 'content-type': 'application/json' });
        res.end('{"error":"internal"}');
      } finally {
        const elapsedMs = Number(process.hrtime.bigint() - started) / 1e6;
        span.setAttribute('http.response.status_code', status);
        const errorStatus = markError(status);
        if (errorStatus) span.setStatus(errorStatus);
        requestDuration().record(elapsedMs / 1000, {
          'http.request.method': method,
          'http.route': route,
          'http.response.status_code': status,
        });
        // Health probes would drown the interesting lines.
        if (route !== '/health') {
          log(status >= 500 ? 'error' : 'info', 'request completed', {
            http_route: route,
            http_status: status,
            duration_ms: Math.round(elapsedMs),
          });
        }
        span.end();
      }
    },
  );
};

export const createApp = () => createServer(handle);
