# CS6620 Final Project Proposal
## Cloud-Based Compliance & Audit Platform for Banking APIs

**Team:** 3 members
**Platform:** AWS (Academy Learner Lab)
**Repo:** [CS6620 final-project](./README.md)

---

## 1. Executive Summary

We propose a **compliance and audit platform** that continuously tests a bank's internal applications and APIs for security vulnerabilities, and produces **tamper-evident evidence** suitable for regulatory review (PCI-DSS, SOC 2, FFIEC).

The platform orchestrates **two scanning engines**:
- The provided **SAST scanner** — audits source code before deployment
- The provided **API pentester** — audits running APIs on a scheduled cadence

Both engines are containerized, run on-demand or on cron, and emit immutable reports into retention-locked storage. A React dashboard lets compliance officers review findings, export evidence packages for auditors, and prove that scans ran on schedule.

---

## 2. Target User & Use Case

**Primary user:** The internal compliance / information-security team at a mid-sized bank.

**Problem they face:**
- Regulators require *continuous* evidence that application security controls are in place — not just a snapshot.
- Manual scanning is unreliable: scans get skipped, reports get lost, and evidence trails are hard to assemble when auditors arrive.
- Running two independent scan types (code + runtime) is operationally expensive without automation.

**What they get from our platform:**
- Automated scheduled scans (daily/weekly) with proof-of-run logs
- Immutable, versioned report storage with retention policy
- Dashboard summarizing current compliance posture
- One-click evidence export for external auditors
- Alerts on new high-severity findings AND on missed scheduled scans
- A platform-level audit log of who viewed or exported what (meta-audit)

**Non-goals:** Multi-tenant SaaS, authentication for external auditors, bank-domain integrations. Platform serves one organization.

---

## 3. Architecture

```mermaid
graph TB
    subgraph Users
        CO[Compliance Officer<br/>Browser]
    end

    subgraph Frontend
        CF[CloudFront CDN]
        S3UI[S3 Static Site<br/>React Dashboard]
    end

    subgraph API
        Cognito[Cognito User Pool<br/>Auth + MFA]
        APIG[API Gateway]
        Orch[Lambda<br/>Scan Orchestrator]
    end

    subgraph Triggers
        EB[EventBridge Scheduler<br/>Cron Rules]
    end

    subgraph Workers
        ECS1[ECS Fargate Task<br/>SAST Scanner<br/>Docker]
        ECS2[ECS Fargate Task<br/>API Pentester<br/>Docker]
    end

    subgraph Storage
        S3R[S3 Bucket<br/>Object Lock + Versioning<br/>Scan Reports]
        S3G[S3 Glacier<br/>Long-term Archive]
        RDS[(RDS PostgreSQL<br/>Scan Metadata<br/>in private subnet)]
        SM[Secrets Manager<br/>Target API Creds]
    end

    subgraph Observability
        CT[CloudTrail<br/>Platform Audit Log]
        CW[CloudWatch<br/>Logs + Alarms]
        SNS[SNS Topic]
        Email[Email / Slack]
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
    SNS --> Email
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

### Request flow — scheduled scan
1. **EventBridge** cron rule fires (e.g., daily 02:00 UTC).
2. Rule invokes the **Lambda orchestrator** with a target config.
3. Orchestrator starts the appropriate **ECS Fargate task** (SAST or Pentest) with target details from **Secrets Manager**.
4. Fargate task runs the scan, writes the raw report JSON to **S3 (Object Lock enabled)**, writes metadata (scan id, timestamp, target, finding counts by severity, S3 object key + version id) to **RDS PostgreSQL** (`scans`, `findings`, `targets`, `exports` tables).
5. **CloudWatch** monitors task exit code; failure triggers **SNS** alert ("missed heartbeat").
6. If high-severity findings exist, orchestrator publishes to **SNS** → email / Slack.

### Request flow — on-demand scan
1. Compliance officer logs in via **Cognito** → React dashboard.
2. Hits "Run scan now" → **API Gateway** → **Lambda orchestrator** (same code path as scheduled).
3. Dashboard polls RDS for scan status, then renders the report on completion.

### Evidence export
1. Dashboard presents a date range + report selector.
2. On export, Lambda generates a signed evidence bundle (JSON + PDF) from the S3 reports, writes an audit entry.
3. **CloudTrail** records the API call. Auditors can later verify who exported what.

---

## 4. AWS Service Justifications

| Service | Role | Why this over alternatives |
|---|---|---|
| **ECS Fargate** | Run both scanner containers | Docker requirement is checked; no server management; scales to zero between scans (cheap on Learner Lab). Chosen over EC2 (manual) and Lambda (15-min timeout risk for long pentest runs). |
| **S3 + Object Lock** | Immutable scan report storage | Object Lock gives *write-once, read-many* semantics required for tamper-evident audit trails. Versioning preserves history. Lifecycle rules push old reports to Glacier for cheap long-term retention. |
| **RDS (PostgreSQL)** | Scan metadata, findings, exports, audit index | Compliance workloads are read-heavy with ad-hoc queries ("show all HIGH findings last quarter for API X", "which scans were missed this month?"). A relational schema (`scans`, `findings`, `targets`, `exports`) with SQL `JOIN`s and `GROUP BY` fits auditor queries naturally. Chosen over DynamoDB because auditor queries are not simple key lookups and we want foreign-key integrity between scans and their findings. Deployed in a private subnet; accessed by Lambda (VPC-attached) and Fargate tasks via a dedicated security group. Daily automated snapshots to S3 for backup. |
| **IAM** | Per-service least-privilege roles | Every component gets its own role: `fargate-sast-role` and `fargate-pentest-role` (read Secrets Manager entry for *their* target only; write their own S3 prefix; insert into RDS); `lambda-orchestrator-role` (start ECS task, publish to SNS, read RDS); `reviewer-role` (read-only on reports/RDS, for compliance officers via Cognito group); `admin-role` (lifecycle + legal-hold overrides, gated by MFA). Enforces the "who can do what" discipline that auditors ask about and is itself audited via CloudTrail. |
| **EventBridge Scheduler** | Cron for scheduled scans | Managed cron with retry policies and native invocation of Lambda. The invocation history itself serves as proof-of-run evidence. |
| **Lambda** | Orchestrator (both trigger paths) | Scheduled trigger and on-demand trigger share the same orchestration logic. Pay-per-invocation suits infrequent compliance scans. |
| **API Gateway** | Public API endpoint | Managed TLS, throttling, Cognito authorizer integration — avoids reinventing auth and ingress in Node. |
| **Cognito** | User authentication | Built-in MFA satisfies a common compliance control. User pool handles password policy, lockouts, and audit events out of the box. |
| **S3 + CloudFront** | Static React frontend hosting | Cheap, globally cached, serverless. Standard pattern for SPAs. |
| **Secrets Manager** | Target API credentials, Slack webhook | Secrets are rotated and access is logged in CloudTrail — explicitly required for no-hardcoded-secrets grading rubric. |
| **SNS** | Alert fan-out | Decouples alert publishers from subscribers (email, Slack, PagerDuty extensible later). |
| **CloudWatch** | Logs + alarms | Captures task logs and triggers alerts on failed/missed scans — the "scan didn't run" alarm is itself an audit control. |
| **CloudTrail** | Platform audit log | **The compliance platform must itself be auditable.** Records every API call: who exported which evidence, when. Differentiator vs. a generic scanning service. |

### Alternatives considered (open-source stack)

Each AWS service above has a self-hosted equivalent — e.g., **MinIO** instead of S3, **PostgreSQL on EC2** instead of RDS, **Keycloak** instead of Cognito, **OpenSearch** for log search, **Wazuh** for security monitoring. We chose the AWS-managed options because: (a) Learner Lab billing favors managed services that scale to zero, (b) the course rubric asks us to use at least two AWS services beyond EC2, and (c) running our own identity server and object store would consume weeks of time that is better spent on the compliance features (Object Lock, retention, evidence export) that differentiate the platform. A future production port to a non-AWS cloud would substitute the above open-source components without changing the application code.

---

## 5. Compliance-Specific Design Features

These are the features that distinguish our platform from a generic "scanner on AWS":

1. **Immutable report storage** — S3 Object Lock + Versioning. Reports cannot be altered or deleted during the retention window, even by admins.
2. **Retention lifecycle** — S3 Lifecycle rules transition reports to Glacier after 90 days; retention span configurable to match regulatory requirements (e.g., 7 years for SOX).
3. **Proof-of-run evidence** — EventBridge invocation history + CloudWatch logs demonstrate that scheduled scans actually executed. Missed scans fire a `ScanMissed` alarm.
4. **Signed evidence export** — Downloadable bundle (JSON + PDF) per scan, with timestamp and S3 version ID, suitable for handing to external auditors.
5. **Platform-level audit log** — CloudTrail captures every AWS API call made within the account: who ran a scan, who downloaded which report (by S3 object version id), who changed an IAM role. CloudTrail logs are written to a dedicated S3 bucket with Object Lock enabled, so the audit trail itself is tamper-evident. Logs are retained for 7 years (matching SOX) and are queryable with Athena when auditors arrive. A monthly `CloudTrailLogDelivery` alarm flags any gap in log delivery.
6. **Dual evidence streams** — SAST (pre-deploy) + Pentest (runtime) together cover both halves of the SDLC — the pattern auditors expect.
7. **Retention policy** — formal table of what we keep and for how long:

   | Data type | Retention | Storage class / location | Lock mode |
   |---|---|---|---|
   | Raw scan reports (JSON) | 7 years | S3 Standard → Glacier after 90 days | S3 Object Lock, Governance mode in dev, Compliance mode in prod |
   | Scan metadata & findings | 7 years | RDS PostgreSQL (daily snapshot to S3) | Logical delete only; row-level versioning via `deleted_at` |
   | Exported evidence bundles | 7 years | S3 Standard → Glacier after 1 year | Object Lock, legal-hold eligible |
   | CloudTrail audit logs | 7 years | Dedicated S3 bucket (CloudTrail-managed) | Object Lock, Compliance mode |
   | Alert history (SNS deliveries) | 1 year | CloudWatch Logs | Auto-expire via log retention |
   | Container / scanner logs | 90 days | CloudWatch Logs | Auto-expire |

   Retention windows are configurable per deployment to match the controlling regulation (e.g., PCI-DSS requires 1 year, SOX 7 years, some bank regulators demand longer).

8. **IAM role model** — three personas and five service roles, documented in Terraform:
   - *Personas (Cognito groups):* `reviewer` (read-only on dashboard + reports), `operator` (can trigger on-demand scans), `admin` (can modify schedules, apply legal holds; MFA required).
   - *Service roles:* `fargate-sast-role`, `fargate-pentest-role`, `lambda-orchestrator-role`, `eventbridge-scheduler-role`, `cloudtrail-s3-writer-role`.
   - Every role is scoped to the minimum resources it needs (specific S3 prefixes, specific Secrets Manager entries, specific RDS tables). No wildcard `*` policies.

---

## 6. Technology Stack

- **Compute:** AWS ECS Fargate, AWS Lambda
- **Storage:** AWS S3 (Object Lock + Versioning), RDS PostgreSQL, S3 Glacier (or second S3 bucket if Glacier is restricted in Learner Lab)
- **Backend:** Node.js / Express (extending the provided SAST and Pentest services)
- **Frontend:** React (chosen for industry alignment and component ecosystem; hosted as a static SPA on S3 + CloudFront)
- **Auth:** AWS Cognito
- **IaC:** Terraform (preferred) or AWS CDK — all infrastructure versioned in Git
- **Containerization:** Docker (both scanners packaged as images, pushed to ECR)
- **Observability:** CloudWatch, CloudTrail, SNS
- **CI/CD (optional stretch):** GitHub Actions to build Docker images and push to ECR

---

## 7. Team Roles

| Role | Owner | Responsibilities |
|---|---|---|
| **Infrastructure & AWS** | Member 1 | All AWS resources via IaC: ECS cluster + task definitions, S3 buckets with Object Lock, DynamoDB tables, Cognito pool, EventBridge rules, SNS topic, CloudTrail, networking (VPC, security groups), Secrets Manager entries |
| **Backend & Docker** | Member 2 | Extend the Node.js SAST and Pentest services to write to S3/DynamoDB; write Dockerfiles; build the Lambda orchestrator; evidence-export bundle generation (JSON + PDF) |
| **Frontend & Integration** | Member 3 | React dashboard (login, scan history, finding details, export UI); Cognito auth integration; API Gateway wiring; alert-config UI; end-to-end testing |

Cross-cutting concerns (monitoring, documentation, demo prep) are shared.

---

## 8. Milestones (8 weeks)

| Week | Deliverable |
|---|---|
| **W1** | Proposal reviewed with instructor. Repo structure finalized. AWS Learner Lab access verified for all required services. |
| **W2** | Both scanners dockerized and runnable locally. S3 buckets with Object Lock, RDS PostgreSQL instance (private subnet) with `scans`/`findings`/`targets`/`exports` schema, ECR repos provisioned via IaC. |
| **W3** | ECS Fargate task definitions deployed. EventBridge schedule firing. End-to-end "scheduled scan → S3 report" working from AWS console. |
| **W4** | Cognito + API Gateway + Lambda orchestrator wired. On-demand scan trigger via `curl` to API Gateway works. React scaffold with login page. |
| **W5** | Dashboard shows scan history and findings. Evidence download (JSON) works. |
| **W6** | SNS alerting live (new high-severity findings, missed-scan alarm). CloudTrail configured. PDF evidence export. |
| **W7** | Hardening: no hardcoded secrets, security group review, retention lifecycle rules applied. End-to-end testing. Documentation. |
| **W8** | Demo rehearsal + defense. Submit. |

---

## 9. Demo Plan

The demo tells a compliance story in five beats:

1. **Setup** — Show the included `test-target.js` running as a mock "online banking API."
2. **Scheduled scan proof** — Open EventBridge, show the cron rule and its recent invocation history ("we proved scans ran").
3. **On-demand audit** — Log in to the dashboard as the compliance officer, trigger an on-demand pentest against the mock API, watch it complete.
4. **Finding + alert** — Dashboard shows a new high-severity finding; Slack/email alert fires in real time.
5. **Evidence export + audit trail** — Download the signed evidence bundle; open CloudTrail to show the export was recorded with the user, timestamp, and object version.

---

## 10. Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Learner Lab may restrict certain services (Cognito, EventBridge) | **Week 1 spike:** verify every service in the stack is enabled before building. Fallbacks: swap Cognito for API Gateway API keys; swap EventBridge for a cron-driven Lambda. |
| Learner Lab session timeouts | All infrastructure defined in IaC so we can tear down and recreate in minutes. No manual console state. |
| ECS Fargate cold-start latency on infrequent on-demand scans | Expected (~30 s). Dashboard shows a progress spinner; not a problem for a compliance workload where latency doesn't matter. |
| Object Lock is irreversible — accidental misconfiguration locks reports forever | Use *Governance mode* (overridable with elevated permissions) during development; switch to *Compliance mode* only when final retention policy is agreed. |
| Credit burn | Scale ECS tasks to zero when idle. Use smallest Fargate size. Monitor cost daily. |

---

## 11. Future Extensions (out of scope, mentioned for defense)

- Multi-tenant SaaS for serving multiple banks
- GitHub Actions integration (SAST on every PR, blocking merge on high-severity)
- Additional SAST language support (Python, Java)
- Correlation engine linking SAST findings to runtime pentest findings
- Compliance-framework-specific report templates (PCI-DSS mapping, SOC 2 mapping)

---

## 12. Open Questions for the Instructor

1. Is **Terraform** (via Learner Lab CLI) acceptable for IaC, or must we use AWS CDK / console-only?
2. Does Learner Lab permit **Cognito** and **EventBridge Scheduler**? If not, we fall back to API Gateway API keys and a cron-Lambda.
3. Is **S3 Object Lock** permitted? (Some educational AWS environments disable it.)
4. Expected level of documentation — architecture decision records, runbooks, both?
5. Any constraints on the public URL (custom domain vs. default CloudFront URL)?
6. Is **S3 Glacier** available in Learner Lab? If not, we fall back to a second S3 bucket in the Standard-IA (Infrequent Access) tier to simulate the "cold archive" layer, keeping the same lifecycle-rule interface.
