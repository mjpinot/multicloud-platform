# ADR-003: Argo CD Sync Policy — App-of-Apps, Auto-sync by Environment

- **Status**: Accepted

## Context

Argo CD can sync automatically (self-heal + prune) or manually. Which policy per environment,
and which bootstrap pattern (App-of-Apps vs ApplicationSet)?

## Decision

- **Bootstrap**: App-of-Apps (single `platform-root` Application manages child Applications)
- **dev**: `automated: { prune: true, selfHeal: true }` — full auto
- **staging**: `automated: { prune: true, selfHeal: true }` — full auto
- **prod**: `automated: { prune: true, selfHeal: true }` with **sync windows** (change freeze
  outside business hours) and Argo Rollouts canary gating the actual pod rollout

## Why

**Auto-sync everywhere (self-heal):** Git is the single source of truth. Manual sync
inevitably creates drift ("I'll just kubectl patch it now, fix Git later" — later never comes).
Self-heal reverts manual changes within the refresh interval (3m default), so the only
way to change the cluster is a Git commit. This is the core GitOps discipline.

**Why we still gate prod:** auto-sync applies manifests; Argo Rollouts gates the
*deployment*. Even with auto-sync, a bad image will roll out slowly (10%→25%→50%)
with automated rollback on SLO breach. The canary analysis is our safety net, not the sync policy.

**App-of-Apps over ApplicationSet:**
- Our environments are fixed (dev/staging/prod), not dynamic. ApplicationSet shines
  when you generate Applications from a list (e.g. one per tenant/cluster) — we don't.
- App-of-Apps is a plain Application YAML, trivially reviewable in a PR.
- Adding a new environment = adding one file to `bootstrap/apps/`, reviewed like any code.

**Sync windows for prod:** block syncs outside 09:00–16:00 UTC Mon–Fri unless emergency.
Reduces 3am bad-rollout risk; emergencies use `argocd app sync --force` with on-call approval.

## Trade-offs

- Self-heal + HPA conflict: Argo CD sees HPA's `spec.replicas` change as drift.
  Mitigated with `ignoreDifferences` on `/spec/replicas` (already in the Application manifests).
- App-of-Apps requires a manually-created "root" — chicken-and-egg at bootstrap. We accept
  one `kubectl apply` at cluster creation, then everything is Git-driven.
