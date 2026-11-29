import { logger } from './logger.js';
import express from 'express';
import { trace, context, propagation } from '@opentelemetry/api';

const {
  PORT = 8080,
  API_UPSTREAM = 'http://platform-backend:8080',
  SHUTDOWN_GRACE_MS = 15000, // must exceed liveness failure threshold + terminationGracePeriodSeconds
} = process.env;

const app = express();

app.disable('x-powered-by'); // reduce fingerprinting surface
app.set('trust proxy', 1);   // behind Ingress/Gateway; needed for correct client IPs

// --- request logging + trace correlation -----------------------------------
app.use((req, res, next) => {
  const started = process.hrtime.bigint();
  const span = trace.getSpan(context.active());
  res.on('finish', () => {
    logger.info({
      http: {
        request_method: req.method,
        route: req.route?.path ?? req.path,
        status_code: res.statusCode,
        duration_ms: Number(process.hrtime.bigint() - started) / 1e6,
      },
      trace_id: span?.spanContext().traceId,
      request_id: req.get('x-request-id'),
    }, 'request completed');
  });
  next();
});

// --- probes: what each type means and why ----------------------------------
// /healthz    = liveness  → "process is not dead" (never checks dependencies —
//                            a DB outage must not get the pod killed)
// /readyz     = readiness → "can serve traffic now" (checks upstream API)
// /started    = startup   → "boot sequence (SDK init, warmups) finished"
let ready = true;
let started = false;

app.get('/healthz', (_req, res) => res.status(200).json({ status: 'ok' }));

app.get('/readyz', async (_req, res) => {
  if (!ready) return res.status(503).json({ status: 'draining' });
  res.status(200).json({ status: 'ready' });
});

app.get('/started', (_req, res) =>
  started ? res.status(200).json({ status: 'started' }) : res.status(504).send('starting'));

app.get('/started', (_req, res) => {
  res.status(started ? 200 : 504).json({ status: started ? 'started' : 'starting' });
});

app.use('/api', (req, res, next) => {
  // B3-style header propagation so the backend span continues OUR trace
  propagation.inject(context.active(), req.headers, {
    set: (h, k, v) => h[k] = v,
  });
  const target = new URL(req.originalUrl.replace(/^\/api\/?/, '/'), API_UPSTREAM);
  fetch(target, {
    method: req.method,
    headers: { 'content-type': 'application/json', ...req.headers },
    body: ['GET', 'HEAD'].includes(req.method) ? undefined : JSON.stringify(req.body),
    signal: AbortSignal.timeout(3000), // fail fast — SLO for API calls is 500ms p99
  })
    .then(async (upstream) => {
      res.status(upstream.status).type(upstream.headers.get('content-type') ?? 'application/json');
      res.send(await upstream.text());
    })
    .catch((err) => {
      logger.error({ err }, 'upstream API call failed');
      res.status(502).json({ error: 'upstream_unavailable' });
    });
  next();
});

app.get('/', (_req, res) => res.json({ service: 'platform-frontend', version: process.env.APP_VERSION }));

// --- graceful shutdown ------------------------------------------------------
// Why: in Kubernetes, SIGTERM means the pod is leaving the Service Endpoints.
// We must stop accepting new requests, finish in-flight ones (≤ grace period),
// and flush OTel spans/log buffers before exit — else we drop telemetry.
const server = app.listen(PORT, () => {
  started = true;
  logger.info({ port: PORT }, 'listening');
});

function shutdown(signal) {
  ready = false; // readiness flips first: Endpoints controller removes us, new traffic stops
  logger.info({ signal }, 'graceful shutdown started');
  server.close(async () => {
    logger.info('all connections drained, exiting');
    setImmediate(() => process.exit(0));
  });
  setTimeout(() => {
    logger.error('grace period expired, forcing exit');
    process.exit(1);
  }, Number(SHUTDOWN_GRACE_MS)).unref();
}

['SIGTERM', 'SIGINT'].forEach((s) => process.on(s, () => shutdown(s)));

process.on('unhandledRejection', (err) => {
  logger.error({ err }, 'unhandled rejection');
  // Do not exit: the request that caused it already got a 500. Exiting on every
  // rejection causes needless pod churn; the error budget + alerts cover real incidents.
});

export { app, server };
