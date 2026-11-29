# Disaster Recovery Plan

## RTO / RPO Targets

| Tier | Service | RTO | RPO | Strategy |
|---|---|---|---|---|
| Tier 0 | platform-frontend | < 15 min | 0 (stateless) | Multi-region active/active, Argo CD auto-heal |
| Tier 0 | platform-backend  | < 15 min | 0 (stateless)  | Same |
| Tier 1 | Postgres (config DB) | < 1 h | < 5 min | RDS Multi-AZ + cross-region replica |
| Tier 1 | Terraform state (S3) | < 30 min | < 15 min | S3 versioned + CRR |
| Tier 2 | Argo CD (argocd NS) | < 2 h | < 1 h | Velero daily backup to S3 |

## Failure scenarios and runbooks

### Scenario 1: EKS node group failure (all 3 AZs)
- **Detection**: Prometheus `KubeNodeNotReady` alert within 2 min
- **Failover**: Argo CD ApplicationSet has an Azure AKS peer; promote by updating `targetCluster` in ApplicationSet and committing
- **Traffic switch**: Change AWS Route 53 health check record to point `api.acme.com` at AKS Ingress IP
- **Estimated RTO**: 10–15 min (manual DNS change) or < 5 min (automated via Route 53 health check failover)
- **Test cadence**: Quarterly chaos experiment (see `chaos/node-kill.yaml`)

### Scenario 2: AWS region outage (`eu-west-1`)
- **Failover target**: Azure AKS `westeurope`
- **Data**: Postgres read replica in Azure (using logical replication via Debezium → Azure SQL)
- **DNS**: Route53 latency-based routing with health checks auto-fails over in < 60s
- **Estimated RTO**: < 15 min (fully automated DNS), < 60s for health-check-based routing
- **Comms**: PagerDuty → Slack #platform-incidents within 2 min of alert

### Scenario 3: Argo CD control plane unavailable
- **Impact**: New deployments blocked; running apps unaffected (Kubernetes objects remain)
- **Recovery**: Velero restore from S3 (`velero restore create --from-backup argocd-daily`)
- **Estimated RTO**: < 30 min

### Scenario 4: Secrets Manager unavailable
- **Impact**: New pods cannot start (ESO cannot inject secrets); existing running pods unaffected
- **Mitigation**: Kubernetes Secrets are retained (`deletionPolicy: Retain`); new pods use existing K8s Secret
- **Recovery**: ESO retries automatically when Secrets Manager comes back (exponential backoff)

## State backup schedule

| Resource | Backup tool | Destination | Frequency | Retention |
|---|---|---|---|---|
| K8s objects (all NS) | Velero | S3 `acme-dr-backups/velero/` | Daily | 30 days |
| Postgres | RDS automated + manual | S3 (encrypted) | Continuous / 1h | 35 days |
| Terraform state | S3 versioning | Same bucket | On every apply | 90 days |
| Argo CD app specs | Git (declarative) | GitHub (3 replicas) | Continuous | Indefinite |

## Chaos / failover test scenarios

```yaml
# chaos/node-kill.yaml — Chaos Mesh experiment
apiVersion: chaos-mesh.org/v1alpha1
kind: NodeChaos
metadata:
  name: kill-workload-node
spec:
  action: node-failure
  mode: random-max-percent
  value: "33"       # kill 1/3 of workload nodes
  selector:
    nodeSelectors:
      role: workload
  duration: 10m
  scheduler:
    cron: "@monthly"
```

Run quarterly, results reviewed in SRE post-mortem documented in `docs/runbooks/`.
