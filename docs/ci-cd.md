# CI/CD & GitOps Delivery Guide

Delivery is split strictly into **Continuous Integration** (GitHub Actions builds, tests, scans, and signs immutable container digests) and **Continuous Delivery** (Argo CD pulls declarative Kustomize overlays into target clusters and Argo Rollouts gates production traffic).

---

## 1. GitHub Actions Pipelines

Both pipelines run on `ubuntu-24.04` with **path filtering** and **concurrency cancellation** (`cancel-in-progress: true`) so unrelated changes do not burn build minutes and stale PR runs cancel automatically.

| Workflow | Trigger Paths | Build & Test Stage | Coverage / Lint Gate | Promotion Jobs |
|---|---|---|---|---|
| `.github/workflows/frontend-ci.yaml` | `apps/frontend/**`, workflow file | Node 22 (`npm ci`, `npm run lint`, `npm test`) | ESLint + Node test runner | `update-gitops` (dev) |
| `.github/workflows/backend-ci.yaml` | `apps/backend/**`, workflow file | Java 21 Temurin (`./mvnw -B verify -Pcoverage`) | JaCoCo `>= 70%` overall & changed files | `update-gitops` (dev) -> `promote-staging` (environment gate) |

### Required GitHub Permissions & Secrets

- **Permissions**: `id-token: write` (OIDC keyless signing & cloud auth), `contents: read`, `packages: write` (GHCR push), `security-events: write` (Trivy SARIF upload).
- **Secrets**: `GITOPS_PAT` — write-scoped token (or GitHub App machine user in production) used solely to commit updated image tags into `gitops/`. No static AWS/Azure keys are stored in GitHub.
- **Environments**: `staging-promote` (configured with GitHub Environment protection rules for controlled promotion).

---

## 2. Container Supply-Chain Security

Every push to `main` produces a cryptographically verifiable software artifact before any cluster can pull it:

1. **Immutable Tagging**: `docker/metadata-action` tags each build with `sha-<40-char-commit-sha>`, branch name, and semver tags.
2. **BuildKit Registry Cache**: Uses `type=registry,ref=<image>:buildcache,mode=max` for ~80% cache hit rates across ephemeral runners.
3. **SLSA Provenance & SPDX SBOM**: `provenance: true` and `sbom: true` attach attestations directly to the OCI image index.
4. **Vulnerability Gate**: `aquasecurity/trivy-action` scans `<image>@<digest>`, uploads SARIF to the GitHub Security tab (`if: always()`), and **fails the pipeline** (`exit-code: 1`) on any `HIGH` or `CRITICAL` CVE.
5. **Keyless Cosign Signing**: Signs `<image>@<digest>` using the GitHub OIDC token via Sigstore Fulcio and records the signature in the Rekor transparency log.
6. **Admission Enforcement**: `k8s/policies/image-verify.yaml` (Kyverno) verifies the keyless Cosign signature at pod admission time in `platform-prod` and mutates the pod spec to pin `@sha256` digests.

---

## 3. GitOps Promotion & Loop Prevention

After signing succeeds, the `update-gitops` job patches the Kustomize overlay:

```bash
cd gitops/apps/frontend/overlays/dev
kustomize edit set image \
  "ghcr.io/<owner>/platform-frontend=ghcr.io/<owner>/platform-frontend:sha-<commit-sha>"
git commit -m "chore(gitops): frontend dev -> sha-<commit-sha> [skip ci]"
git push
```

Because the commit touches only `gitops/` (outside the `apps/**` path filter) and includes `[skip ci]`, it never triggers an infinite CI loop.

---

## 4. Argo CD Bootstrap & Sync Discipline

- **Root Application** (`gitops/bootstrap/app-of-apps.yaml`): `platform-root` watches `gitops/bootstrap/apps` on `main` with `prune: true`, `selfHeal: true`, `CreateNamespace=true`, and `ServerSideApply=true`.
- **HPA Drift Prevention**: Child Applications (e.g., `frontend-dev.yaml`) configure `ignoreDifferences` on `/spec/replicas` so Argo CD self-heal does not fight HorizontalPodAutoscaler scaling decisions.
- **Notifications**: Root annotations route `on-sync-succeeded` to `#platform-deployments` and `on-health-degraded` to `#platform-incidents`.

---

## 5. Production Canary Rollouts (`Argo Rollouts`)

Production overlays (`gitops/apps/frontend/overlays/prod/rollout.yaml`) use a 6-replica `Rollout` integrated with Gateway API `HTTPRoute` (`frontend-route`) and Prometheus `AnalysisTemplate` (`success-rate`):

| Step | Canary Weight | Pause Duration | Automated Gate (`success-rate`) |
|---|---|---|---|
| **Step 1** | `10%` | `2m` | 5 samples @ 30s: 5xx error ratio `< 1%` AND p99 latency `< 500ms` (abort after 2 failures) |
| **Step 2** | `25%` | `5m` | Same Prometheus SLO verification |
| **Step 3** | `50%` | `5m` | Same Prometheus SLO verification |
| **Step 4** | `100%` | Promote | Canary becomes stable version |

If either metric breaches its threshold twice consecutively, Argo Rollouts automatically aborts the rollout and shifts 100% of traffic back to `frontend-stable`.
