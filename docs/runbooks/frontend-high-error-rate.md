# Runbook: Frontend High Error Rate (5xx)

- **Triggering Alert**: `FrontendHighErrorBudgetBurn` (`severity: page`, `team: platform`)
- **Customer Impact**: Elevated HTTP 5xx responses; 30-day error budget burning at `>= 14x`
- **Target Triage Time**: Mitigate or roll back within `10 minutes`

---

## Step 0 — Acknowledge & Assess Scope (0–2 min)

1. Acknowledge the PagerDuty incident to halt escalation timers.
2. Post an initial status message in `#platform-incidents`.
3. Determine blast radius (single pod, single AZ, or cluster-wide):

```bash
kubectl -n platform-prod get pods -l app.kubernetes.io/name=frontend -o wide
kubectl -n platform-prod top pods -l app.kubernetes.io/name=frontend
```

---

## Step 1 — Check Recent Deployments & Canary Rollouts (Most Common Cause)

Inspect Argo CD sync history and active Argo Rollouts canary progression:

```bash
argocd app history frontend-prod
kubectl argo rollouts list rollouts -n platform-prod
kubectl argo rollouts status frontend -n platform-prod
```

If a canary rollout is in progress and has not yet auto-aborted:

```bash
# Immediately halt canary and shift 100% traffic back to stable
kubectl argo rollouts abort frontend -n platform-prod

# Roll back to previous stable revision
kubectl argo rollouts undo frontend -n platform-prod
```

> Critical GitOps Step: Immediately revert the offending image tag commit in `gitops/apps/frontend/overlays/prod/kustomization.yaml`. Otherwise Argo CD `selfHeal: true` will re-apply the broken image on the next 3-minute reconciliation cycle.

---

## Step 2 — Isolate Upstream vs. Frontend Failures (502 Diagnosis)

Check Grafana's **Backend Dashboard** (error ratio + p99 latency) and trace a failing request using its `X-Trace-Id` header in **Tempo**:

- **Backend degraded**: Pivot to backend triage and inspect database / downstream dependencies.
- **Backend healthy, frontend returning `502 upstream_unavailable`**: Verify in-cluster DNS, NetworkPolicies, and ClusterIP reachability from a frontend pod:

```bash
kubectl -n platform-prod exec deploy/frontend -- \
  wget -qO- http://platform-backend:8080/actuator/health/readiness
```

---

## Step 3 — Check Resource Exhaustion & Spot Interruptions

```bash
kubectl -n platform-prod describe hpa frontend
kubectl -n platform-prod get events --field-selector involvedObject.kind=Pod --sort-by='.lastTimestamp' | tail -30
```

- **HPA pinned at `maxReplicas` (20)**: Inspect Karpenter provisioning logs and AWS EC2 Spot interruption events.
- **Pods restarting with `OOMKilled` (exit code `137`)**: Compare actual memory usage against the `256Mi` memory limit in `gitops/apps/frontend/base/deployment.yaml` and raise via PR (note: CPU limits are intentionally unset to avoid throttling p99 latency).

---

## Step 4 — Escalation & Communications

| Role | Trigger | Channel |
|---|---|---|
| **Primary On-Call** | Immediate on alert | PagerDuty + `#platform-incidents` |
| **Secondary / Team Lead** | Unresolved after `15 min` | PagerDuty escalation |
| **External Status Page** | User-facing impact `> 10 min` | Notify Comms Lead (owns status template) |

---

## Step 5 — Post-Incident Follow-Up (Within 48 Hours)

Publish a blameless post-incident report covering:
1. Exact timeline (detection, mitigation, full recovery)
2. Root cause & contributing factors
3. Total 30-day error budget consumed
4. Concrete follow-up actions with owners (e.g., adding endpoint-specific latency checks to `AnalysisTemplate`).
