# ADR-004: Synchronous REST vs. Event-Driven Communication

- **Status**: Accepted
- **References**: `apps/frontend/src/server.js`, `apps/backend/`

---

## Context

The frontend calls the backend via REST inside EKS. As the backend integrates with the GCP ML tier and the on-premises ERP system across VPN links, we must decide where to keep synchronous HTTP versus introducing asynchronous message brokers.

## Decision

- **Frontend -> Backend (In-Cluster)**: Synchronous REST over ClusterIP / Gateway API.
- **Backend -> GCP ML Tier**: Asynchronous event streaming (Amazon MSK mirrored to GCP Pub/Sub).
- **Backend -> On-Premises ERP**: Asynchronous queue with Dead-Letter Queue (DLQ) and idempotent consumers.

## Rationale

- **Protect SLOs from Cross-Cloud Latency**: Cross-cloud RTT (`eu-west-1` to BigQuery) is 30–80ms. Fanning out three synchronous calls would consume the entire `200ms` backend p99 latency budget.
- **Decouple Maintenance Windows**: The legacy on-premises ERP has monthly maintenance windows. Async queuing buffers writes gracefully without cascading timeouts or retry storms.
- **Keep User Read-After-Write Simple**: Adding a broker between frontend and backend adds 10–20ms latency and distributed failure complexity with no resilience benefit.

## Trade-Offs

- Requires operating dual paradigms (REST + MSK/Pub/Sub) and Avro schema governance.
- Distributed tracing becomes mandatory across async boundaries — satisfied by OpenTelemetry instrumentation from day one.
