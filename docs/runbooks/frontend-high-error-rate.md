# Runbook: Frontend High Error Rate (5xx)

**Alert**: `FrontendHighErrorBudgetBurn` (severity: page)
**Impact**: users seeing errors / failed requests; error budget burning ≥ 14x

## 0. Acknowledge & assess (first 2 minutes)

1. Acknowledge PagerDuty to stop escalation timer
2. Check scope: one pod, all pods, one AZ, or all AZs?
   ```bash
   kubectl -n platform-prod get pods -l app=frontend -o wide
   kubectl -n platform-prod top pods -l app=frontend
   ```

## 1. Was there a recent deployment? (most common cause)

```bash
argocd app history frontend-prod
kubectl argo rollouts list rollouts -n platform-prod
kubectl argo rollouts status frontend -n platform-prod
```

If a rollout is mid-canary and the analysis template hasn't fired yet, **abort it**:

```bash
kubectl argo rollouts abort frontend -n platform-prod
```

Rollback to previous stable:

```bash
kubectl argo rollouts undo frontend -n platform-prod
```

Then revert the Git commit in `gitops/apps/frontend/overlays/prod` (Argo CD self-heal
will otherwise re-apply the bad tag).

## 2. Is it upstream? (backend 502s)

Grafana → Backend dashboard → error rate + p99.
- Backend degraded → switch to backend runbook, escalate if DB involved
- Backend healthy but frontend 502s → check service mesh / DNS:
  ```bash
  kubectl -n platform-prod exec deploy/frontend -- \
    wget -qO- http://platform-backend:8080/actuator/health
  ```

## 3. Resource exhaustion?

```bash
kubectl -n platform-prod describe hpa frontend
kubectl -n platform-prod get events --field-selector involvedObject.kind=Pod | tail -30
```

- HPA at maxReplicas → node capacity: check Karpenter events, spot interruptions
- OOMKilled pods (exit 137) → check memory limit vs actual usage; raise limit via PR

## 4. Escalation

- Primary: on-call platform engineer
- Secondary: team lead (after 15 min unresolved)
- Comms: post in #platform-incidents with severity, ETA, blast radius. If user-facing
  > 10 min, comms team posts status-page update (they own the template).

## 5. Post-incident

File incident report within 48h: timeline, root cause, error budget consumed,
action items with owners (e.g. "add canary analysis on latency for POST endpoints").
