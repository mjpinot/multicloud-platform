# Contributing to Multi-Cloud Platform

Thank you for contributing to `mjpinot/multicloud-platform`. This repository models strict production platform engineering standards — every change flows through Git review, automated validation, and declarative reconciliation.

---

## 1. Golden Rules

1. **No Manual Cluster Mutations**: Never apply ad-hoc `kubectl edit` or `kubectl patch` changes to live environments. All cluster changes must be committed under `gitops/` or `k8s/`.
2. **Zero Plaintext Secrets**: Never commit API keys, cloud credentials, kubeconfigs, or passwords. Use External Secrets Operator (`ExternalSecret`) backed by AWS Secrets Manager or Azure Key Vault.
3. **Architecture Decisions Require an ADR**: Any structural change (new cloud provider, mesh, ingress controller, autoscaler, or secret engine) must be proposed via a new ADR under `docs/adr/NNN-short-title.md` before modifying Terraform modules.

---

## 2. Local Validation Before Opening a PR

### Frontend Changes (`apps/frontend/**`)

```bash
cd apps/frontend
npm ci
npm run lint
npm test
```

### Backend Changes (`apps/backend/**`)

```bash
cd apps/backend
./mvnw -B verify -Pcoverage   # Enforces >= 70% JaCoCo coverage
```

### Terraform Changes (`infra/terraform/**`)

```bash
cd infra/terraform/envs/prod
terraform fmt -check -recursive ../../
terraform init -backend=false
terraform validate
```

### Kubernetes & GitOps Changes (`gitops/**`, `k8s/**`)

```bash
kustomize build gitops/apps/frontend/overlays/dev > /dev/null
kustomize build gitops/apps/frontend/overlays/prod > /dev/null
```

---

## 3. Commit & PR Conventions

Use Conventional Commits so release notes and GitOps automation remain legible:

- `feat(infra): add AWS Transit Gateway peering module`
- `fix(frontend): remove duplicate /started probe handler`
- `docs(adr): add ADR-006 service mesh evaluation`
- `chore(gitops): frontend dev -> sha-<commit> [skip ci]` *(reserved for CI automation)*

---

## 4. Pull Request Checklist

- [ ] Changes are scoped cleanly (avoid mixing app code, Terraform, and GitOps refactors in one PR)
- [ ] Security controls preserved (non-root UID `1001`, `readOnlyRootFilesystem: true`, least-privilege IAM)
- [ ] Observability preserved (structured JSON logging + OpenTelemetry trace propagation)
- [ ] Documentation updated (`README.md`, `docs/terraform-reference.md`, or ADR as applicable)
