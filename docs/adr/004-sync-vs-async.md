# ADR-004: Synchronous REST vs Event-Driven Service Communication

- **Status**: Accepted

## Context

Frontend ↔ backend is REST today. Backend ↔ GCP ML tier and backend ↔ on-prem ERP need
a decision: keep everything synchronous HTTP, or introduce a message bus?

## Decision

**Synchronous for user-facing request/response. Event-driven (Kafka/MSK) for
cross-cloud and integration flows.**

- Frontend → Backend: REST (in-mesh, Gateway API routing)
- Backend → GCP ML (batch scoring): async via Amazon MSK → GCP Pub/Sub mirroring
- Backend → on-prem ERP sync: async queue with DLQ, no synchronous calls across VPN

## Why

**Synchronous across a VPN/peering link is a reliability anti-pattern:**
- The on-prem ERP has a monthly maintenance window. A synchronous call chain
  means our API inherits that window as downtime.
- Cross-cloud RTT (EKS eu-west-1 → BigQuery) is 30-80ms. A request fan-out of 3
  such calls burns the entire 200ms p99 SLO.
- Timeouts and retries across organisational boundaries produce cascading failures
  (the classic "retry storm kills the database" incident shape).

**Async for those flows gives:**
- Decoupled availability: ERP down → queue grows, API stays green
- Natural backpressure and replay (DLQ + re-drive)
- Exactly-once-ish semantics with idempotent consumers + offset commits

**Why keep frontend→backend synchronous:** it's a single request/response with
consistency expectations (user reads what they just wrote). Introducing a broker
here adds 10-20ms latency and a whole distributed-systems failure mode for zero gain.

## Trade-offs

- Two communication paradigms → more operational tooling (MSK + Pub/Sub mirroring)
- Event schema governance needed (we use Avro + schema registry)
- Debugging async flows requires distributed tracing to be mandatory, not optional —
  which is why OTel is wired into both services from day one
