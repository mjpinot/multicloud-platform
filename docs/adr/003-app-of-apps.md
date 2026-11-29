# ADR-003: Argo CD Sync Policy — App-of-Apps & Auto-Sync by Environment

- **Status**: Accepted
- **References**: `gitops/bootstrap/app-of-apps.yaml`, `gitops/bootstrap/apps/frontend-dev.yaml`

---

## Context

We need both a cluster bootstrap pattern (App-of-Apps vs. ApplicationSet) and a sync policy (`automated` vs. manual) across `dev`, `staging`, and `prod`.

## Decision

- **Bootstrap Pattern**: App-of-Apps — a single `platform-root` Application reconciles child Application specs in `gitops/bootstrap/apps/`.
- **Sync Policy**: `automated: { prune: true, selfHeal: true }` across `dev`, `staging`, and `prod`.
- **Production Guardrails**: Enforce Argo CD **sync windows** (09:00–16:00 UTC Mon–Fri, overrideable via `argocd app sync --force` during emergencies) and gate actual pod traffic via **Argo Rollouts** canary analysis.

## Rationale

- **Eliminate Drift**: Manual sync invites ad-hoc `kubectl patch` hotfixes that diverge from Git. `selfHeal: true` reverts out-of-band mutations within Argo CD's reconciliation loop.
- **Separate Manifest Sync from Traffic Cutover**: Auto-sync delivers desired state promptly, while Argo Rollouts safely shifts traffic `10% -> 25% -> 50% -> 100%` with automated Prometheus rollback.
- **Explicit Environment Review**: Because environments are fixed (`dev/staging/prod`), adding a new environment is a plain YAML file in `gitops/bootstrap/apps/` reviewed in a PR.

## Trade-Offs

- **HPA Conflict**: Argo CD treats HPA replica changes as drift unless ignored; mitigated via `ignoreDifferences` on `/spec/replicas`.
- **Bootstrap Chicken-and-Egg**: Requires one initial `kubectl apply -f gitops/bootstrap/app-of-apps.yaml` at cluster creation.
