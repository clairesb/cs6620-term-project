#!/usr/bin/env bash
# One-shot deploy: scanner infra + orchestrator (repo root) -> dashboard infra -> frontend env.
# Run from the repo root:  ./scripts/deploy.sh <image_tag>
#   e.g. ./scripts/deploy.sh sha-e67ea5a
#
# Prereqs: terraform >= 1.6, aws CLI, valid Learner Lab credentials
#          (source .envrc if you use .credentials/aws).
# Thanks, Claude!
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE_TAG="${1:-}"
if [[ -z "$IMAGE_TAG" ]]; then
  echo "usage: $0 <image_tag>   (Docker Hub tag of the sast/pentest images)" >&2
  exit 1
fi

echo "==> checking AWS credentials"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
echo "    account $ACCOUNT_ID"

# ---- 1. Scanner infra + orchestrator Lambda (repo root) -----------------------------
echo "==> [1/3] terraform apply (repo root: VPC, ALB, ECS, audit bucket, orchestrator)"
terraform -chdir="$ROOT_DIR" init -input=false
terraform -chdir="$ROOT_DIR" apply -input=false -auto-approve -var "image_tag=$IMAGE_TAG"

ORCH_ARN="$(terraform -chdir="$ROOT_DIR" output -raw orchestrator_lambda_arn)"
ORCH_NAME="$(terraform -chdir="$ROOT_DIR" output -raw orchestrator_lambda_function_name)"

# ---- 2. Dashboard infra (Cognito + API Gateway + dashboard-api) ---------------------
DASH="$ROOT_DIR/infra/dashboard"

# First run only: create terraform.tfvars with the LabRole ARN. Never overwrites yours.
if [[ ! -f "$DASH/terraform.tfvars" ]]; then
  echo "lambda_execution_role_arn = \"arn:aws:iam::${ACCOUNT_ID}:role/LabRole\"" > "$DASH/terraform.tfvars"
  echo "    wrote $DASH/terraform.tfvars"
fi

# Always regenerated (gitignored via *.tfvars); Terraform auto-loads *.auto.tfvars.
cat > "$DASH/orchestrator.auto.tfvars" <<TFVARS
orchestrator_lambda_arn           = "${ORCH_ARN}"
orchestrator_lambda_function_name = "${ORCH_NAME}"
TFVARS

echo "==> [2/3] terraform apply (infra/dashboard)"
terraform -chdir="$DASH" init -input=false
terraform -chdir="$DASH" apply -input=false -auto-approve

cat <<DONE

Orchestrator: ${ORCH_ARN}
