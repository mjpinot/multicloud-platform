# SLI / SLO Definitions & Error Budget Policy

Service Level Objectives (SLOs) act as the quantitative contract between Product Engineering and SRE. They directly drive **PagerDuty burn-rate alerts**, **Argo Rollouts canary gates** (`k8s/platform/argo-rollouts/analysis-templates.yaml`), and **release-freeze governance**.

---

## 1. Service: `platform-frontend`

| SLI | PromQL / Measurement Definition | 30-Day Rolling SLO | 30-Day Error Budget |
|---|---|---|---|
| **Availability** | `(HTTP 2xx + 3xx) / total requests` | `>= 99.9%` | `43.2 minutes` downtime |
| **Error Ratio** | `HTTP 5xx / total requests` | `<= 0.1%` | `1,000` errors per `1,000,000` requests |
| **Latency (p95)** | `histogram_quantile(0.95, http_server_duration)` | `<= 300ms` | `4.32 hours` violation window |
| **Latency (p99)** | `histogram_quantile(0.99, http_server_duration)` | `<= 500ms` | Aligned with Argo Rollouts `p99-latency` gate |

---

## 2. Service: `platform-backend`

| SLI | Measurement Definition | 30-Day Rolling SLO | 30-Day Error Budget |
|---|---|---|---|
| **Availability** | Spring Actuator `/actuator/health/readiness == UP` | `>= 99.95%` | `21.6 minutes` downtime |
| **API Success Rate** | `(non-5xx) / total requests` on `/api/v1/*` | `>= 99.9%` | `43.2 minutes` equivalent |
| **Latency (p99)** | `/api/v1/*` request duration histogram | `<= 200ms` | Enforced by keeping hot path strictly in-cluster |

---

## 3. Error Budget Burn-Rate Policy

| Burn Rate & Window | Budget Consumed | Operational Action |
|---|---|---|
| `<= 1x` steady | On schedule | Normal feature delivery and progressive rollouts |
| `> 5x` for `1 hour` | `~0.7%` / hr | Page on-call engineer; halt non-critical releases |
| `> 14x` for `5 min` **OR** `> 2x` for `1h` | `~2%` in 1h | **Page immediately** (`severity: page`); freeze all deployments; declare incident |
| `100%` exhausted (30-day window) | `0%` remaining | Feature freeze — engineering shifts exclusively to reliability & tech-debt items until budget recovers |

---

## 4. Prometheus Recording & Alerting Rules

```yaml
groups:
  - name: slo_frontend
    interval: 30s
    rules:
      - record: job:http_requests_total:rate5m
        expr: sum by (job, status_code) (rate(http_server_duration_seconds_count[5m]))

      - record: job:http_success_rate5m
        expr: |
          sum(rate(http_server_duration_seconds_count{http_status_code!~"5.."}[5m]))
          /
          sum(rate(http_server_duration_seconds_count[5m]))

      - alert: FrontendHighErrorBudgetBurn
        expr: |
          (
            job:http_success_rate5m < bool 0.999
            and
            job:http_success_rate5m < bool 0.999 offset 1h
          ) * 14 > 1
        for: 2m
        labels:
          severity: page
          team: platform
        annotations:
          summary: "Frontend error budget burning at >= 14x for > 2 min"
          runbook: "docs/runbooks/frontend-high-error-rate.md"
```

---

## 5. Alignment with Argo Rollouts Canary Analysis

During production deployments, `k8s/platform/argo-rollouts/analysis-templates.yaml` evaluates two live Prometheus metrics over 5 samples at 30-second intervals (`2.5 min` per canary step):

- **`error-ratio`**: Fails if 5xx ratio `>= 1%` for 2 consecutive samples (`failureLimit: 2`).
- **`p99-latency`**: Fails if p99 latency `>= 500ms` for 2 consecutive samples (`failureLimit: 2`).
