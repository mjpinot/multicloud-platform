# ADR-002: Kustomize vs. Helm for Deployment Manifests

- **Status**: Accepted
- **Scope**: All Kubernetes manifests under `gitops/` and `k8s/`

---

## Context

Argo CD requires a deterministic way to render Kubernetes manifests across `dev`, `staging`, and `prod`. Candidates: Kustomize, Helm, or raw duplicated YAML per environment.

## Decision

- **Kustomize** for all **first-party application manifests** (`platform-frontend`, `platform-backend`).
- **Helm** exclusively for consuming **third-party charts** (`kube-prometheus-stack`, `external-secrets`, `kyverno`, `argo-rollouts`).

## Rationale

- **Diffs Over Templates**: Kustomize overlays (`overlays/dev`, `overlays/prod`) express environment differences as declarative patches. Pull request reviewers see exact YAML diffs rather than debugging nested Go templates and `values.yaml` precedence chains.
- **Zero Extra DSL**: Native to `kubectl` and Argo CD; CI promotion uses idempotent `kustomize edit set image`.
- **Pragmatic Ecosystem Reuse**: Upstream operators ship and maintain Helm charts; re-implementing them in Kustomize creates unnecessary maintenance burden.

## Trade-Offs

- Kustomize lacks native release rollback commands — Argo CD + Git revert provides auditable rollbacks instead.
- Cross-application ordering relies on Argo CD sync waves rather than Helm chart sub-dependencies.
- If future multi-tenant cluster count grows dynamically, Argo CD `ApplicationSet` + Helm may supersede this ADR.
