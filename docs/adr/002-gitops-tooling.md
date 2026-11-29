# ADR-002: Kustomize vs Helm for Deployment Manifests

- **Status**: Accepted

## Context

We need a templating/rendering tool for Kubernetes manifests across dev/staging/prod,
driven by Argo CD. Candidates: Kustomize, Helm, raw YAML per env.

## Decision

**Kustomize** for first-party application manifests (frontend, backend).
**Helm** only for third-party charts (Prometheus, Kyverno, Argo Rollouts themselves).

## Why

**Kustomize strengths for our case:**
- The base manifests live next to app code (`apps/*/base/`), reviewed by the app team
- Overlays are diffs, not templates — a `git diff` on an overlay shows exactly what
  changes in staging vs prod, with no hidden values.yaml logic
- No templating language to debug; no "which values file overrode which" games
- Native to `kubectl` and Argo CD — zero extra tooling

**Why not Helm for our apps:**
- Helm's values layering (default → values → values-override → set flags) makes
  the effective configuration invisible until you run `helm template`
- Every Helm chart is essentially a new DSL; app teams waste time on chart plumbing
  instead of their service
- Kustomize composition (`overlays/dev` → `base`) is Git-native: PR review sees the
  real diff

**Why Helm still wins for third-party:**
- The ecosystem ships Helm charts (kube-prometheus-stack, external-secrets). Writing
  Kustomize equivalents means re-implementing upstream. We consume charts, we don't author them.

## Trade-offs

- Kustomize has no release/rollback concept — Argo CD provides that via Git history revert
- Cross-app composition (e.g. "deploy frontend only if backend chart deployed") needs
  Argo CD sync waves, not Helm dependencies
- If we later need dynamic, parameter-heavy deployments (many tenant clusters),
  ApplicationSet + Helm may supersede this ADR
