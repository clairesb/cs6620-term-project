# infra/dashboard/ — Terraform for the Dashboard Slice

Everything the React compliance dashboard needs on AWS: identity, API surface, and the read-side Lambda that pulls scan evidence out of the shared audit S3 bucket. Deliberately **does not** build the scanners, VPC, ECS, ALB, or audit bucket — those live in Claire's Terraform at the repo root.

Owner: Hui (Role 3).

## What this Terraform creates

| Resource | Purpose |
|---|---|
| Cognito User Pool + App Client + Hosted UI domain | Users sign in here; groups: `reviewer`, `operator`, `admin` |
| HTTP API Gateway + Cognito JWT authorizer | Public TLS front door; rejects requests without a valid JWT |
| **`dashboard-api` Lambda** | Read side of the compliance loop. Lists Claire's audit S3 bucket, pairs request/response records by `requestId`, reshapes into `/scans`, `/scans/{id}/findings/{id}`, and `POST /scans/{id}/export` (presigned S3 URL) |
| Lambda + API Gateway CloudWatch log groups | Access + handler logs |
| **`POST /scans/run` route** (feature-flagged) | Lights up only when `var.orchestrator_lambda_arn` is set; forwards to Claire's write-side orchestrator Lambda |

## What it deliberately does NOT create

- S3 + CloudFront for frontend hosting — this Learner Lab's SCP denies `cloudfront:CreateOriginAccessControl` and `s3:GetBucketObjectLockConfiguration`. Frontend runs locally via `cd ../../frontend && npm run dev`. See `hosting.tf` for the explanatory stub.
- VPC, ECS, ALB, scanner task definitions, audit S3 bucket — Claire's `main_claire_test.tf` at repo root.

## Deploy

```bash
# From this directory:
terraform init
cp terraform.tfvars.example terraform.tfvars    # then edit to fill in your account id
terraform apply
```

Capture the `frontend_env_block` output and pipe it into `../../frontend/.env.local`:

```bash
terraform output -raw frontend_env_block > ../../frontend/.env.local
```

## Inputs

See `variables.tf`. Key ones:

| Variable | Default | When to set |
|---|---|---|
| `lambda_execution_role_arn` | — (required) | Set to `arn:aws:iam::<your-account>:role/LabRole` for Learner Lab |
| `audit_bucket` | `""` | Leave empty for auto-resolve to `audit-logs-<account>-<region>`. Set explicitly if Claire's bucket name diverges |
| `orchestrator_lambda_arn` | `""` | Empty = `/scans/run` route stays dormant. Set once Claire ships her orchestrator Lambda |
| `orchestrator_lambda_function_name` | `""` | Required paired with the ARN (AWS invoke-permission wants the short name separately) |
| `lambda_log_level` | `"info"` | Set to `"debug"` when triaging the integration path |

## Handler code

- `dashboard-api/index.mjs` — the Lambda. Single-file Node 20 ESM. Depends only on `@aws-sdk/client-s3`, `@aws-sdk/s3-request-presigner`, `@aws-sdk/client-sts` (all pre-bundled by the Lambda Node 20 runtime; no `node_modules/`).

## Related docs

- `../../Docs/milestone-2/architecture-integrated.html` — Milestone 2 integrated architecture
- `../../Docs/milestone-2/ORCHESTRATOR_API_CONTRACT.md` — event shape Claire's orchestrator will receive
- `../../Docs/milestone-1/ROLE3_WALKTHROUGH.md` — bilingual deep-dive
