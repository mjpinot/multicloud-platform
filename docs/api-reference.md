# Applications, API & Observability Reference

The platform runs two reference microservices engineered to demonstrate cloud-native operability: graceful `SIGTERM` draining, separated Kubernetes probes, structured NDJSON logging with trace correlation, and vendor-neutral OpenTelemetry export.

---

## 1. Frontend Service (`apps/frontend`)

- **Runtime**: Node.js `>= 22` (`node:22-alpine`, unprivileged user `app` UID `1001`)
- **Framework**: Express `4.21.x`, Pino `9.5.x`, OpenTelemetry Node SDK `0.200.x`
- **Instrumentation Bootstrap**: `NODE_OPTIONS="--import /app/src/tracing.js"` ensures OTel patches load before Express or `http` modules initialize.

### HTTP Endpoints

| Path | Method | Response | Behavior |
|---|---|---|---|
| `/` | `GET` | `200 OK` | Returns `{"service":"platform-frontend","version":"<APP_VERSION>"}` |
| `/api/*` | `ALL` | Proxied status / `502` | Strips `/api` prefix, injects OTel propagation headers, forwards to `API_UPSTREAM` with a `3000ms` timeout |
| `/healthz` | `GET` | `200 OK` | Liveness probe — returns `{"status":"ok"}` without checking upstream dependencies |
| `/readyz` | `GET` | `200 OK` / `503` | Readiness probe — flips to `503 {"status":"draining"}` immediately on `SIGTERM`/`SIGINT` |
| `/started` | `GET` | `200 OK` / `504` | Startup probe — returns `200` once `app.listen()` binds to `PORT` |

### Environment Variables

| Variable | Default | Source in K8s | Purpose |
|---|---|---|---|
| `PORT` | `8080` | Container ENV | HTTP listen port |
| `API_UPSTREAM` | `http://platform-backend:8080` | Deployment / Config | Upstream Spring Boot API base URL |
| `SHUTDOWN_GRACE_MS` | `15000` | Container ENV | Drain timeout (must be `<` K8s `terminationGracePeriodSeconds`) |
| `APP_ENV` | `development` | Downward API (`metadata.namespace`) | Environment tag for logs and OTel resource |
| `APP_VERSION` | `0.0.0` | Build / Release ENV | Reported on `/` and structured log base fields |
| `LOG_LEVEL` | `info` | Deployment ENV | Pino log threshold |
| `OTEL_SERVICE_NAME` | `platform-frontend` | Deployment ENV | OpenTelemetry `service.name` attribute |
| `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` | `http://otel-collector:4318/v1/traces` | Deployment ENV | OTLP HTTP trace destination |
| `DB_PASSWORD`, `API_KEY` | *(required in prod)* | ESO `frontend-secrets` | Injected via `envFrom.secretRef` (never stored in Git) |

---

## 2. Backend Service (`apps/backend`)

- **Runtime**: Java `21` (Eclipse Temurin JRE Alpine, layered JAR via `jarmode=layertools`, UID `1001`)
- **JVM Tuning**: `-XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Djava.security.egd=file:/dev/./urandom`
- **Graceful Shutdown**: `server.shutdown=graceful` with `spring.lifecycle.timeout-per-shutdown-phase=20s`

### REST & Actuator Endpoints

| Path | Method | Query / Body | Response | Notes |
|---|---|---|---|---|
| `/api/v1/products` | `GET` | `?page=0&size=20` | `200 OK` (JSON array) | Sets `app.page` span attribute and returns `X-Trace-Id` response header |
| `/api/v1/products/{id}` | `GET` | Path `id` | `200 OK` / `404 Not Found` | Sample catalog contains `p-1` (Widget) and `p-2` (Gadget) |
| `/api/v1/products` | `POST` | `{name, price, description}` | `201 Created` | Assigns UUID and returns created record |
| `/actuator/health/liveness` | `GET` | — | `200 OK` | Container `HEALTHCHECK` and K8s liveness target |
| `/actuator/health/readiness` | `GET` | — | `200 OK` | K8s readiness target |
| `/actuator/prometheus` | `GET` | — | `200 OK` (OpenMetrics) | Scraped by Prometheus for SLI/SLO evaluation |
| `/actuator/info` | `GET` | — | `200 OK` | Build/service info (`/env` and `/heapdump` explicitly excluded) |

---

## 3. Observability Pipeline (`k8s/observability/otel-collector.yaml`)

All telemetry flows through the central **OpenTelemetry Collector** in the `monitoring` namespace so backend observability tools can be swapped without redeploying application pods:

| Pipeline | Receiver | Processors | Exporter |
|---|---|---|---|
| **Traces** | OTLP gRPC (`:4317`) / HTTP (`:4318`) | `memory_limiter` (400 MiB), `batch` (5s / 1000), `resourcedetection` (env/eks/azure/gcp/system), `tail_sampling` | `otlphttp/tempo` (`http://tempo.monitoring:4318`) |
| **Metrics** | OTLP gRPC / HTTP | `memory_limiter`, `batch`, `resourcedetection` | `prometheus` scrape endpoint (`0.0.0.0:8889`) |
| **Logs** | OTLP gRPC / HTTP | `memory_limiter`, `batch`, `resourcedetection` | `loki` (`http://loki.monitoring:3100/loki/api/v1/push`) |

### Tail-Sampling Policy

1. **Error traces**: `100%` retained (`status_code: [ERROR]`)
2. **High-latency traces**: `100%` retained when duration `> 500ms` (aligned with frontend p99 SLO)
3. **Nominal traffic**: `5%` probabilistic sample to control storage cost

---

## 4. Known Source Items Flagged During Audit

When preparing these services for live cluster deployment, address two code items identified during repository inspection:

1. **`apps/frontend/src/server.js`**: Remove the duplicate `app.get('/started', ...)` handler and remove the trailing `next()` inside `app.use('/api', ...)` so Express waits for the asynchronous `fetch()` proxy call instead of falling through to a 404.
2. **`apps/backend/src/main/resources/application.yaml`**: Consolidate the duplicate `sampler:` key under `otel.traces` into a single valid YAML block, and move `<appender-ref>` inside the matching `<springProfile>` blocks in `logback-spring.xml`.
