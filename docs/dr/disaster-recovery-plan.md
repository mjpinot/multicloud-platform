# Disaster Recovery & Business Continuity Plan

This plan defines Recovery Time Objectives (RTO), Recovery Point Objectives (RPO), failover mechanics from **AWS `eu-west-1`** to **Azure `westeurope`**, backup retention policies, and mandatory quarterly game-day validation.

---

## 1. Recovery Objectives (RTO / RPO)

| Tier | Component | Target RTO | Target RPO | Recovery Strategy |
|---|---|---|---|---|
| **Tier 0** | `platform-frontend` | `< 15 min` | `0` (stateless) | Warm AKS peer + Argo CD auto-sync + Route 53 health-check failover |
| **Tier 0** | `platform-backend` | `< 15 min` | `0` (stateless) | Warm AKS peer + Argo CD auto-sync + Route 53 health-check failover |
| **Tier 1** | Config Database (PostgreSQL) | `< 1 hour` | `< 5 min` | RDS Multi-AZ + cross-cloud logical replication (Debezium -> Azure SQL) |
| **Tier 1** | Terraform State (S3) | `< 30 min` | `< 15 min` | S3 versioning + Cross-Region Replication (CRR) |
| **Tier 2** | Argo CD Control Plane | `< 2 hours` | `< 1 hour` | Daily Velero backup to S3 + declarative Git repo rebuild |

---

## 2. Failure Scenarios & Failover Procedures

### Scenario A: EKS Node Group Failure (All 3 AZs)

- **Detection**: Prometheus `KubeNodeNotReady` alert fires within `2 min`.
- **Failover Steps**:
  1. Promote the Azure AKS warm DR peer by updating the target cluster in Argo CD / GitOps manifests and committing to `main`.
  2. Verify AKS `workspot` Spot pool scales up from `0` and pods pass `/readyz` + `/actuator/health/readiness`.
  3. Switch Route 53 record for `api.acme.com` to the Azure AKS Ingress IP (or allow automated Route 53 health-check failover).
- **Expected RTO**: `< 5 min` (automated DNS health checks) / `10–15 min` (manual cutover).

### Scenario B: Full AWS `eu-west-1` Region Outage

- **Failover Target**: Azure AKS in `westeurope` (`10.20.0.0/16`).
- **Database Promotion**: Promote the Azure PostgreSQL/SQL read replica fed by Debezium logical replication and verify write consistency.
- **Secrets Continuity**: AKS workloads authenticate via Azure Workload Identity against `ClusterSecretStore/azure-keyvault`.
- **DNS Cutover**: Route 53 latency-based routing with health checks fails over in `< 60 seconds`.
- **Communications**: PagerDuty triggers Slack `#platform-incidents` within `2 min`.

### Scenario C: Argo CD Control Plane Unavailable

- **Blast Radius**: Running workloads remain completely unaffected; only new GitOps syncs are paused.
- **Recovery**:
  ```bash
  velero restore create --from-backup argocd-daily
  kubectl -n argocd rollout status deploy/argocd-server
  ```
- **Expected RTO**: `< 30 min`.

### Scenario D: AWS Secrets Manager Unavailable

- **Blast Radius**: Existing running pods continue serving; ESO cannot refresh secrets until API recovers.
- **Built-in Mitigation**: `ExternalSecret` resources set `deletionPolicy: Retain`, keeping existing Kubernetes Secrets intact so newly scheduled pods can still start using cached secret values. ESO automatically retries with exponential backoff.

---

## 3. Backup & Retention Schedule

| Asset | Backup Mechanism | Destination | Frequency | Retention |
|---|---|---|---|---|
| **Cluster Objects (All NS)** | Velero | S3 `acme-dr-backups/velero/` | Daily | `30 days` |
| **PostgreSQL Database** | RDS Automated + Snapshots | Encrypted S3 | Continuous / 1h | `35 days` |
| **Terraform State** | S3 Object Versioning + CRR | Versioned S3 bucket | Every `apply` | `90 days` |
| **Argo CD / GitOps Specs** | Declarative Git | GitHub (replicated) | Continuous | Indefinite |

---

## 4. Quarterly Chaos & Failover Validation

Failover assumptions rot if untested. Run the Chaos Mesh node-failure experiment quarterly (store under `chaos/node-kill.yaml`) and record findings in a post-drill report:

```yaml
apiVersion: chaos-mesh.org/v1alpha1
kind: NodeChaos
metadata:
  name: kill-workload-node
spec:
  action: node-failure
  mode: random-max-percent
  value: "33"
  selector:
    nodeSelectors:
      role: workload
  duration: 10m
  scheduler:
    cron: "@monthly"
```
