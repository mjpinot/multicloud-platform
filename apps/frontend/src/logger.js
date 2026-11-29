// logger.js — structured JSON logger via pino.
// Why pino: fastest Node JSON logger, ndjson output is ingested by Fluent Bit / CloudWatch / Azure Monitor
// without any transforms; correlation IDs are added automatically in middleware.
import pino from 'pino';

export const logger = pino({
  level: process.env.LOG_LEVEL ?? 'info',
  base: {
    service: process.env.OTEL_SERVICE_NAME ?? 'platform-frontend',
    version: process.env.APP_VERSION ?? '0.0.0',
    env: process.env.APP_ENV ?? 'development',
  },
  // ISO timestamps so CloudWatch / Azure Monitor index them as @timestamp
  timestamp: pino.stdTimeFunctions.isoTime,
  // Rename pino default keys to match ECS / OpenTelemetry conventions:
  formatters: {
    level(label) { return { level: label }; },
  },
  // In production never pretty-print (perf); dev gets human-readable output
  // by running: `node src/server.js | pino-pretty`
});
