# Cloud-Based Compliance & Audit Platform for Banking APIs

**Team:** Hui Luo · Claire · Ikenna
**Course:** CS6620 — Cloud Computing (Spring 2026)
**Platform:** AWS Academy Learner Lab

---

## 1. Customer & Use Case

**Customer:** Internal compliance and information-security team at a mid-sized bank.

**Problem:** Regulators (PCI-DSS, SOC 2, FFIEC) demand *continuous* evidence that application-security controls are in place — not a point-in-time snapshot. Today, scans are manual: runs get skipped, reports get lost, and assembling an evidence trail for an external auditor is a scramble.

**What the platform does:**
- Runs **SAST** scans on the bank's internal code repositories and **Pentest** scans on live banking APIs, on a cron schedule *and* on demand from a dashboard.
- Stores every scan report in **tamper-evident** S3 (Object Lock + versioning) with a configurable retention policy (7 years for SOX).
- Lets compliance officers download **signed evidence bundles** (JSON + PDF) for external auditors.
- Alerts the team on **new high-severity findings** *and* on **missed scheduled scans**.
- Keeps a **platform-level audit log** (CloudTrail) so the compliance tool is itself auditable.

**Scope:** single organization, two scanner engines, scheduled + on-demand runs, immutable evidence storage.
**Out of scope:** multi-tenant SaaS, external-auditor accounts, bank-domain data integrations.

---

## 2. Architecture Diagram

```mermaid
graph TB
    subgraph Users
        CO[Compliance Officer<br/>Browser]
    end

    subgraph Frontend
        CF[CloudFront]
        S3UI[S3 Static Site<br/>React Dashboard]
    end

    subgraph API_Layer
        Cognito[Cognito<br/>Auth + MFA]
        APIG[API Gateway]
        Orch[Lambda<br/>Scan Orchestrator]
    end

    subgraph Triggers
        EB[EventBridge Scheduler<br/>Cron Rules]
    end

    subgraph Workers_in_VPC
        ECS1[ECS Fargate<br/>SAST Container]
        ECS2[ECS Fargate<br/>Pentest Container]
    end

    subgraph Storage
        S3R[S3 Bucket<br/>Object Lock + Versioning<br/>Scan Reports]
        S3G[S3 Glacier<br/>Archive]
        RDS[(RDS PostgreSQL<br/>Scan Metadata)]
        SM[Secrets Manager]
    end

    subgraph Observability
        CT[CloudTrail<br/>Audit Log]
        CW[CloudWatch<br/>Logs + Alarms]
        SNS[SNS Topic]
        Alerts[Email / Slack]
    end

    CO --> CF --> S3UI
    S3UI --> Cognito
    S3UI --> APIG
    APIG --> Orch
    EB --> Orch
    Orch --> ECS1
    Orch --> ECS2
    ECS1 --> SM
    ECS2 --> SM
    ECS1 --> S3R
    ECS2 --> S3R
    ECS1 --> RDS
    ECS2 --> RDS
    S3R -.lifecycle.-> S3G
    ECS1 --> CW
    ECS2 --> CW
    CW --> SNS
    SNS --> Alerts
    CT -.audits.-> S3R
    CT -.audits.-> APIG

    style CF fill:#FF9900
    style S3UI fill:#FF9900
    style Cognito fill:#FF9900
    style APIG fill:#FF9900
    style Orch fill:#FF9900
    style EB fill:#FF9900
    style ECS1 fill:#FF9900
    style ECS2 fill:#FF9900
    style S3R fill:#FF9900
    style S3G fill:#FF9900
    style RDS fill:#FF9900
    style SM fill:#FF9900
    style CT fill:#FF9900
    style CW fill:#FF9900
    style SNS fill:#FF9900
```

---

## 3. Data Flow

**Scheduled scan (primary path):**

1. **EventBridge Scheduler** fires a cron rule (e.g., daily 02:00 UTC).
2. Rule invokes **Lambda orchestrator** with a target config.
3. Orchestrator reads target credentials from **Secrets Manager** → launches the right **ECS Fargate task** (SAST or Pentest container).
4. Fargate task runs the scan and writes:
   - raw report JSON → **S3** (Object Lock = immutable).
   - metadata (scan id, timestamp, finding counts, S3 version id) → **RDS PostgreSQL**.
5. **CloudWatch** watches exit code; failure or missed schedule → **SNS** → email/Slack.
6. **CloudTrail** records every AWS API call throughout.

**On-demand scan + evidence export:**

1. Compliance officer signs in via **Cognito** (MFA) → React dashboard (CloudFront + S3).
2. "Run scan now" → **API Gateway** → same **Lambda orchestrator**.
3. Dashboard polls **RDS** for status, renders report when complete.
4. "Export evidence bundle" → Lambda assembles signed JSON + PDF from immutable S3 object versions; CloudTrail records the export so the export is itself audit-traceable.

---

## 4. AWS Services + Why Chosen

| Service | Role | Why this (and open-source alternative) |
|---|---|---|
| **ECS Fargate** | Runs SAST and Pentest scanner containers | Docker + no VMs + scales to zero. Chosen over EC2 (manual) and Lambda (15-min limit). *OSS alt:* Kubernetes on EC2 (too complex for 8 weeks). |
| **S3 + Object Lock** | Immutable scan-report storage | WORM semantics required for tamper-evident evidence. *OSS alt:* MinIO (we'd own the ops). |
| **S3 Glacier** | 7-year cold archive | Cheapest tier for rarely-read compliance archives. *Fallback:* S3 Standard-IA if Glacier is disabled in Learner Lab. |
| **RDS (PostgreSQL)** | Scan metadata, findings, exports | Auditors need SQL `JOIN`/`GROUP BY`, FK integrity between scans and findings. Chosen over DynamoDB because queries are not simple key lookups. *OSS alt:* self-hosted PostgreSQL on EC2 (we'd own patching/backups). |
| **EventBridge Scheduler** | Cron for scheduled scans | Managed cron + invocation history = proof-of-run evidence. *OSS alt:* cron on EC2 (SPOF). |
| **Lambda** | Scan orchestrator + evidence-bundle generator | Scheduled and on-demand triggers share one function; pay-per-invocation. *OSS alt:* long-running Node on EC2. |
| **API Gateway** | Public HTTPS endpoint | Managed TLS, throttling, Cognito authorizer. *OSS alt:* NGINX on EC2. |
| **Cognito** | User auth + MFA | Built-in MFA satisfies a common compliance control. *OSS alt:* Keycloak (disproportionate for 3 users). |
| **CloudFront + S3** | Hosts React dashboard | Serverless SPA hosting pattern. *OSS alt:* NGINX on EC2. |
| **Secrets Manager** | Target creds, Slack webhook, DB password | Rotatable; access logged in CloudTrail. Satisfies "no hardcoded secrets". *OSS alt:* HashiCorp Vault. |
| **SNS** | Alert fan-out (email, Slack) | Decouples publisher from subscribers. *OSS alt:* RabbitMQ (overkill). |
| **CloudWatch** | Logs, metrics, alarms (`ScanMissed`, `HighSeverityFinding`) | "Scan didn't run" alarm is itself an audit control. *OSS alt:* Grafana + Loki + Prometheus. |
| **CloudTrail** | Platform audit log — who exported which report | **The compliance platform must itself be auditable.** Logs land in a dedicated Object-Lock bucket (tamper-evident). *OSS alt:* OpenSearch cluster. |
| **IAM** | Per-service least-privilege roles | Narrowly scoped roles for each Fargate task, Lambda, and Cognito group (`reviewer`, `operator`, `admin`). Auditable via CloudTrail. |

**Trade-off summary:** we picked AWS-managed services wherever running the open-source equivalent would consume time better spent on the *compliance* features (Object Lock, retention policy, evidence export, audit log) that differentiate this project.

---

## 5. Success Criteria & Metrics

**Functional**
- F1: Scheduled SAST + Pentest runs complete end-to-end, visible in dashboard history (≥ 1/day each).
- F2: On-demand scan triggered from dashboard completes, p95 latency ≤ 90 s.
- F3: Evidence bundle (JSON + PDF) downloads successfully; ≥ 99% of exports return a complete bundle, signed with S3 object version id.

**Compliance**
- C1: Attempt to overwrite/delete a locked S3 report returns `AccessDenied` (demonstrable live).
- C2: 100% of dashboard-initiated API calls appear in CloudTrail within 15 min.
- C3: Deliberately skipped cron run fires a `ScanMissed` SNS alert within 10 min.
- C4: S3 Lifecycle transitions test object to Glacier/IA on schedule.
- C5: `git grep` + CI secret-scan show no hardcoded secrets.

**Operational**
- O1: `terraform apply` from a clean account provisions the entire stack with no manual console steps.
- O2: Learner Lab weekly spend ≤ $5 idle, ≤ $15 active.
- O3: MTTR from a dropped Fargate task ≤ 15 min.
- O4: `HighSeverityFinding` alerts fire only on *new* HIGH findings (not every re-scan), verified over a 1-week soak.

**Course rubric (hard requirements)**
- Deployed on AWS Learner Lab with a public dashboard URL.
- Uses ≥ 10 AWS services beyond EC2 (far exceeds "≥ 2").
- Docker for both scanner engines (images in ECR).
- Extends — does not replace — the provided SAST and Pentest codebases.
- One Architecture Decision Record (ADR) per non-obvious choice checked into the repo.

**Demo-day acceptance test:** if we can show (1) scheduled scan invocation history, (2) on-demand scan completing in ≤ 90 s, (3) a new HIGH finding + live alert, (4) evidence bundle download + CloudTrail audit entry, (5) AWS refusing to delete a locked object, and (6) `terraform destroy && terraform apply` round-trip — then every criterion above is satisfied.
