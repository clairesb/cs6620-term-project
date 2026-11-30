# Review Notes — Project Generator PDF vs. PROPOSAL.md

Date: 2026-10-13
Scope: `CS6620 Cloud Security Platform - Project Generator.pdf` vs. `PROPOSAL.md`
Purpose: Flag conflicts, highlight what's worth combining, define every academic/technical term in plain English.

---

## 1. One-paragraph summary of each document

**Project Generator PDF** — A template produced by the course's "project generator" web tool. You selected *Customer: Regulated Organization* and *Tool: Both SAST + Pentest*, and it printed a reference architecture called **"Compliance Evidence Vault"**. It's short: a service list (S3, S3 Glacier, RDS, CloudTrail, IAM), 5 implementation steps, and 4 required deliverables. Think of it as a *rubric sketch* — the minimum the grader expects for this customer/tool combo.

**PROPOSAL.md** — Your team's actual proposal: *Cloud-Based Compliance & Audit Platform for Banking APIs*. Much richer than the PDF: adds Cognito auth, ECS Fargate workers, Lambda orchestrator, EventBridge scheduling, SNS alerts, S3 Object Lock, DynamoDB, and a React dashboard. Includes team roles, 8-week milestones, demo plan, risks.

The proposal is clearly a *superset* of the PDF template in ambition — but it also *diverges* from the PDF in a couple of specific choices that are worth defending explicitly.

---

## 2. Conflicts — where the two documents disagree

### 2.1 Database: RDS vs. DynamoDB  **← biggest conflict**
- **PDF says:** `RDS — Audit database`
- **PROPOSAL says:** DynamoDB for scan metadata, with the justification *"schema is simple, access is key-based, and we avoid managing a database instance."*

Both are defensible. But because the generator PDF explicitly names RDS, the grader may expect either RDS or a *strong* justification for departing from it. Your current one-sentence justification is OK but short.

**Options:**
- (a) Keep DynamoDB and strengthen the justification: emphasize that auditors want *fast key-based lookups by scan ID / date*, not ad-hoc SQL joins, and that avoiding a long-lived RDS instance saves Learner Lab credits.
- (b) Switch to RDS (PostgreSQL): more "compliance-friendly" vibe (relational schemas, SQL audit queries, familiar to auditors). Costs more and adds VPC complexity.
- (c) Hybrid: DynamoDB for hot metadata, RDS or Athena-over-S3 for audit-style queries. (Probably overkill for 8 weeks.)

Recommendation: **(a)** — keep DynamoDB but expand the justification in §4 of the proposal with 2–3 extra sentences.

### 2.2 S3 Glacier assumption
- **PDF warns:** *"Glacier may not be available in Learner Lab. Simulate with a separate S3 bucket."*
- **PROPOSAL says:** `S3 Lifecycle rules transition reports to Glacier after 90 days` — with no fallback.

Not a hard conflict (Open Question #3 in your proposal does ask the instructor about Object Lock), but you should add Glacier to that question list, and have the "second S3 bucket" fallback ready.

### 2.3 IAM visibility
- **PDF lists IAM as a top-level service:** `IAM — Least-privilege access`
- **PROPOSAL mentions IAM only implicitly** (Secrets Manager, security groups, Cognito). There is no section called out for IAM roles / least-privilege.

For a *compliance* platform, "who can do what" is a first-class control. Add a short bullet in §4 and §5 about per-service IAM roles (Fargate task role, Lambda execution role, read-only reviewer role for compliance officers).

---

## 3. Worth combining — PDF items your proposal is missing or soft on

The PDF lists **4 required deliverables**. Your proposal covers them, but not all of them have a dedicated section. Making them explicit will make grading easier.

| PDF deliverable | Status in PROPOSAL | Suggested fix |
|---|---|---|
| **Evidence storage demo** | Covered implicitly in §9 Demo Plan (beat 5) | Already fine. |
| **Audit log explanation** | Mentioned in §5 point 5 (CloudTrail), but not expanded | Add 1 short section: "What CloudTrail captures, how long we retain it, how auditors query it." |
| **Retention policy write-up** | Hinted at (§5 point 2: "7 years for SOX") | Add a *dedicated* subsection with a concrete table: data type → retention period → storage class → deletion/legal-hold rule. |
| **Architecture diagram** | ✅ Have it (§3 Mermaid) | Already fine. |

Also from the PDF, worth absorbing:

- **Open-source equivalents** (MinIO, PostgreSQL, Keycloak, OpenSearch, Wazuh): the PDF lists these as *optional alternatives*. You don't have to use them, but adding a one-paragraph "Alternatives considered" in §4 (e.g., *"we chose Cognito over Keycloak because it's AWS-native and avoids self-hosted identity-server operations"*) shows you understand the tradeoffs — that's the kind of thing instructors poke at during defense.
- **Industry tool context** (OpenSCAP, OSQuery): just a sentence somewhere acknowledging that in a real bank these would supplement SAST/Pentest. Earns credibility, costs you nothing.

---

## 4. Overall take

**No fatal conflicts.** The proposal is clearly a *stronger, more ambitious* version of the PDF template. The main gaps are:
1. Database-choice justification (DynamoDB vs. RDS) — needs more defense.
2. Explicit retention policy table.
3. Explicit IAM / least-privilege callout.
4. Glacier fallback for Learner Lab.
5. One-paragraph nod to open-source alternatives.

Fixing these five would make the proposal fully cover the PDF deliverables while keeping your richer architecture. Expect ~1 page of additions to PROPOSAL.md.

---

## 5. Glossary — every term, in plain English

Grouped by theme. If a term shows up in either document, it's in here.

### 5.1 Security testing terms

- **SAST (Static Application Security Testing).** A tool that *reads source code without running it* and looks for patterns that are usually bugs (e.g., `password = "admin"` hardcoded in a file). Fast and cheap; produces false positives.
- **Pentest / Penetration test (dynamic testing).** A tool that *talks to a running server* and tries attack-like requests (SQL injection payloads, missing-auth probes, brute-force attempts) to see how the server responds. Slower; fewer false positives.
- **SDLC (Software Development Life Cycle).** The whole timeline of a software product: design → code → test → deploy → operate. SAST happens early (code stage); pentest happens late (operate stage). "Dual evidence streams" in your proposal means covering both ends.
- **CI/CD (Continuous Integration / Continuous Deployment).** Automated pipelines that build, test, and deploy code every time someone pushes a commit. GitHub Actions is the common example.
- **OpenSCAP / OSQuery / Wazuh / Semgrep / ZAP.** Real-world security tools listed in the PDF as *inspiration only*. OpenSCAP checks a server against a compliance baseline (CIS, STIG). OSQuery lets you query a running computer like it's a SQL database. Wazuh is a free security-monitoring platform. Semgrep is a modern SAST tool. ZAP is a popular pentest proxy. You are *not* required to use any of these.

### 5.2 Compliance / audit terms

- **Compliance.** Following rules set by a regulator or industry body (banking, healthcare, payments). The rules say things like "run security scans at least monthly" or "keep scan evidence for 7 years."
- **PCI-DSS.** Payment Card Industry Data Security Standard — rules for anyone who handles credit-card data.
- **SOC 2.** Service Organization Control 2 — an audit report that proves a company handles customer data securely. Common for SaaS vendors.
- **FFIEC.** Federal Financial Institutions Examination Council — U.S. regulators for banks. They expect banks to continuously assess application security.
- **SOX (Sarbanes-Oxley).** U.S. law requiring public companies to keep financial-related IT records for several years (often 7). That's where "7-year retention" comes from.
- **Tamper-evident / Tamper-proof.** "You can tell if someone changed it." Not literally impossible to alter, but any change is detectable and leaves a trail.
- **WORM (Write-Once-Read-Many).** Storage where you can write a file *once* and then only read it — not overwrite or delete during a retention window. S3 Object Lock implements WORM.
- **Audit trail.** A record of who did what and when. For your platform, both the *scan results* and the *platform usage itself* ("who exported this report") need audit trails.
- **Meta-audit.** Auditing the audit tool itself. If you build a compliance platform, auditors will ask "and who watches *you*?" — that's what CloudTrail is for in your design.
- **Signed evidence bundle.** A package (JSON + PDF) with a timestamp and a cryptographic signature or version ID proving its contents haven't changed since export. Auditors can verify the signature.
- **Governance mode vs. Compliance mode** (S3 Object Lock). Governance = admins with special permission *can* override and delete locked objects (good during development). Compliance = *nobody* can delete until the retention expires, not even AWS root (irreversible — use only in production).
- **Legal hold.** A flag that freezes a specific object from deletion regardless of retention policy (e.g., during litigation).
- **Retention policy.** A document that says: "data of type X is kept for Y years, in storage class Z, then deleted/archived."
- **Least privilege.** Every service / user gets *only* the permissions it needs to do its job — nothing more. Core security principle.

### 5.3 AWS services (every one that appears in either doc)

- **EC2 (Elastic Compute Cloud).** Rentable virtual machines. You install an OS, you install your app. Most control, most maintenance.
- **ECS (Elastic Container Service).** AWS's platform for running Docker containers.
- **Fargate.** A "serverless" variant of ECS — AWS runs the containers; you don't manage any VMs. Pay per second of container runtime.
- **ECR (Elastic Container Registry).** AWS's private Docker image registry. You build an image, push it to ECR, Fargate pulls it from there.
- **Lambda.** AWS's serverless *function* runner. You give it code, AWS runs it on demand. Pay per invocation. Max 15 minutes per run. Perfect for "when X happens, do Y."
- **S3 (Simple Storage Service).** Object storage — think "unlimited folder in the cloud" for files. Cheap, durable, standard choice for reports/artifacts.
- **S3 Object Lock.** Add-on that makes S3 objects WORM-protected for a configured retention period.
- **S3 Versioning.** Keeps every historical version of an object; overwrites don't lose the old copy.
- **S3 Lifecycle rules.** Automatic policies: *"after 90 days, move this object to Glacier"* or *"after 7 years, delete it."*
- **S3 Glacier.** A much cheaper S3 storage class for files you rarely read (archives). Retrieval takes minutes to hours.
- **DynamoDB.** AWS's NoSQL key-value database. Fast, serverless, no SQL joins. Great for "look up by ID" queries.
- **RDS (Relational Database Service).** Managed SQL databases (PostgreSQL, MySQL, etc.). Full SQL, joins, transactions. Costs more and requires VPC.
- **NoSQL vs. SQL.** SQL databases enforce a schema and support complex queries (`JOIN`, `GROUP BY`). NoSQL databases (like DynamoDB) are schema-flexible and optimized for simple key-based reads/writes at scale.
- **EventBridge Scheduler.** Managed cron service — "run this Lambda every day at 2 AM UTC." Keeps an invocation log, which doubles as "proof scans actually ran."
- **API Gateway.** Managed HTTPS front door for your APIs. Handles TLS, throttling, auth integration — so your Node.js doesn't have to.
- **Cognito.** AWS's managed user accounts / login service. Handles passwords, MFA, lockouts, email verification.
- **Cognito User Pool.** The specific container of users (vs. an *Identity Pool*, which gives temporary AWS credentials).
- **CloudFront.** AWS's CDN (Content Delivery Network) — caches your static site at edge locations worldwide so users get it fast.
- **CloudWatch.** AWS's logs + metrics + alarms service. Where your app's logs go; where you set "if error rate > X, alert me."
- **CloudTrail.** AWS's *who-called-which-AWS-API-when* audit log. Different from CloudWatch: CloudWatch is for *your app's* logs, CloudTrail is for *AWS control-plane* activity.
- **SNS (Simple Notification Service).** Pub/sub: one topic, many subscribers (email, SMS, Slack webhook, Lambda). You publish once, everyone subscribed gets a copy.
- **SQS (Simple Queue Service).** A durable message queue. Mentioned in the README examples (not in your proposal). Useful for decoupling: producers drop jobs, workers pick them up.
- **Secrets Manager.** Encrypted store for API keys, database passwords, etc. Access is logged in CloudTrail. Rotates secrets automatically.
- **Parameter Store (SSM Parameter Store).** Cheaper, simpler alternative to Secrets Manager; good for non-secret config too.
- **IAM (Identity and Access Management).** AWS's permissions system. Defines *who* (users, roles) can do *what* (actions) on *which* resources. The backbone of least-privilege.
- **IAM role.** A set of permissions a *service* temporarily assumes. e.g., "Fargate task role" = the permissions your scanner container has while running.
- **VPC (Virtual Private Cloud).** A private network inside AWS that your services run in. Analogous to your company's internal network.
- **Security group.** A firewall rule attached to a resource. "Only allow inbound HTTPS on port 443 from the ALB."
- **Public vs. private subnet.** Public subnets can reach the internet directly (good for load balancers). Private subnets can't, except via NAT (good for databases, workers).
- **NAT Gateway.** Lets things in a private subnet make *outbound* internet calls without being reachable from the internet.
- **ALB (Application Load Balancer).** Distributes incoming HTTP(S) traffic across multiple backend instances. Handles TLS termination and health checks.

### 5.4 Infrastructure / DevOps terms

- **Serverless.** You don't manage the server. AWS does. You pay per request/second instead of per instance-hour. Lambda, Fargate, DynamoDB, API Gateway are serverless. "Scales to zero" means idle cost ≈ $0.
- **Cold start.** When a serverless service hasn't run recently, the first invocation is slower (seconds) because the runtime has to spin up. For a compliance workload (not latency-sensitive) this doesn't matter.
- **Cron / Cron expression.** A terse string like `0 2 * * *` meaning "02:00 every day." Used by EventBridge, Linux crontab, etc., for schedules.
- **IaC (Infrastructure as Code).** Writing your cloud infrastructure as text files you check into Git, instead of clicking around the AWS console. Lets you tear down and recreate everything reproducibly.
- **Terraform.** Popular IaC tool; vendor-neutral (works across AWS, GCP, Azure).
- **AWS CDK (Cloud Development Kit).** AWS-native IaC — write in TypeScript/Python; it generates CloudFormation templates.
- **CloudFormation.** AWS's native YAML/JSON infrastructure-definition format. CDK compiles down to this.
- **Docker.** Software that packages an app + all its dependencies into an *image* that runs identically anywhere ("containerization"). Dockerfile = the recipe.
- **Dockerize / containerize.** Turn a plain app into a Docker image.
- **SPA (Single Page Application).** A website that loads one HTML page and then updates the UI with JavaScript, like a desktop app. React apps are SPAs. Great fit for S3 + CloudFront hosting.
- **MFA (Multi-Factor Authentication).** Login requires more than just a password — usually a code from an app or text. A standard compliance control.
- **TLS / SSL / HTTPS.** TLS is the modern name for SSL — the encryption that makes a URL `https://` instead of `http://`. API Gateway and CloudFront terminate TLS for you.
- **Fan-out.** One event, many recipients. SNS is a fan-out service (one publish → many subscribers notified).
- **Decouple.** Separate two parts of a system via a queue or event, so one can fail/slow down without taking the other with it.
- **Observability.** The ability to see what your system is doing from the outside — logs, metrics, traces, alarms. CloudWatch + CloudTrail together provide this on AWS.
- **Spike** (as in "Week 1 spike" in your risks table). Software-engineering slang for a time-boxed *investigation* to answer a specific question before committing to a plan. ("Spike: does Learner Lab allow Cognito? 2 hours.")
- **Learner Lab.** AWS Academy's sandboxed classroom AWS account. Limited budget, time-limited sessions, some services disabled. You don't use your own credit card.
- **Signed URL.** A short-lived URL that grants access to a private S3 object without needing AWS credentials. Useful for "download this report" links.

---

## 6. Suggested next edits to PROPOSAL.md

If you want to action this review, these are the smallest edits that would close every gap flagged above:

1. **§4 — expand the DynamoDB row** with 2–3 sentences on *why* key-based access fits the audit workload better than RDS.
2. **§4 — add a new row for IAM** ("per-service least-privilege roles, auditable via CloudTrail").
3. **§5 — add point 7: "Dedicated retention policy table"** with columns (data type, retention, storage class, legal-hold rule).
4. **§5 — add point 8: "Platform-wide IAM role model"** (reviewer, operator, admin).
5. **§12 — add Open Question #6:** "Is S3 Glacier available in Learner Lab, or should we simulate with a second S3 bucket?"
6. **§4 (end) — one short paragraph "Alternatives considered"** mentioning MinIO / Keycloak / PostgreSQL and why AWS-native was chosen for this project.

Each of these is a few lines of markdown. Together they should fit on one page.
