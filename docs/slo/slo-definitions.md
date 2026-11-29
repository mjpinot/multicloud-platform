# SLI / SLO Definitions

## Why this document exists

SLOs are operational contracts. They let us answer "are users happy?" with a number
rather than gut feel. They drive: alerting thresholds, error budget burn rates,
rollout gate decisions (Argo Rollouts analysis), on-call escalation, and prioritisation
of reliability work vs feature work.

---

## Service: platform-frontend

| SLI | Measurement | SLO (30-day rolling) |
|---|---|---|
| Availability | (HTTP 2xx + 3xx) / total requests | ≥ 99.9% |
| Latency p95 | histogram_quantile(0.95, http_server_duration) | ≤ 300ms |
| Latency p99 | histogram_quantile(0.99, ...) | ≤ 500ms |
| Error ratio | 5xx / total requests | ≤ 0.1% |

Error budget (30 days): 43.2 min downtime | 4.32 hours p95 latency violation

## Service: platform-backend

| SLI | Measurement | SLO (30-day rolling) |
|---|---|---|
| Availability | Actuator /health == UP | ≥ 99.95% |
| API success rate | (non-5xx) / total | ≥ 99.9% |
| Latency p99 | /api/v1 endpoints | ≤ 200ms |

Error budget (30 days): 21.6 min downtime

---

## Error budget policy

| Burn rate | Action |
|---|---|
| > 1x (consuming on-schedule) | Normal operations |
| > 5x for 1 hour | Page on-call; halt non-critical releases |
| > 14x for 5 min OR > 2x for 1h | Page + freeze all deployments; incident declared |
| Budget exhausted | Reliability work takes priority over all features until next period |

## Prometheus recording rules (abbreviated)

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
          / sum(rate(http_server_duration_seconds_count[5m]))

      - alert: FrontendHighErrorBudgetBurn
        expr: |
          (
            job:http_success_rate5m < bool 0.999
            and
            job:http_success_rate5m < bool 0.999 offset 1h
          ) * 14 > 1
        for: 2m
        labels: { severity: page, team: platform }
        annotations:
          summary: "Frontend error budget burning at 14x for > 2 min"
          runbook: https://wiki.acme.com/runbooks/frontend-high-error-rate
```
