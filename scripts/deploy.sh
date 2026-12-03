#!/usr/bin/env bash
# One-shot deploy: scanner infra + orchestrator (repo root) -> dashboard infra -> frontend env.
# Run from anywhere (repo root, scripts/, or elsewhere):
#   ./scripts/deploy.sh <image_tag>      # from the repo root
#   ./deploy.sh <image_tag>              # from scripts/
#   e.g. ./scripts/deploy.sh sha-e67ea5a
#
# Prereqs: terraform >= 1.6, aws CLI, valid Learner Lab credentials
#          (source .envrc if you use .credentials/aws).
set -euo pipefail

# Resolve the repo root from this file's location, not the caller's cwd, so it works
# from the root, from scripts/, or from anywhere else. Also tolerates this file being
# moved to the repo root.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$HERE/main_claire_test.tf" ]]; then ROOT_DIR="$HERE"; else ROOT_DIR="$(cd "$HERE/.." && pwd)"; fi
if [[ ! -f "$ROOT_DIR/main_claire_test.tf" ]]; then
  echo "can't find the repo root (looked for main_claire_test.tf in $ROOT_DIR)" >&2
  exit 1
fi
cd "$ROOT_DIR"   # so relative paths (e.g. .credentials/aws from .envrc) behave the same everywhere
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

# ---- 3. Frontend env ----------------------------------------------------------------
echo "==> [3/3] writing frontend/.env.local"
terraform -chdir="$DASH" output -raw frontend_env_block > "$ROOT_DIR/frontend/.env.local"

cat <<DONE

Deployed.
  Orchestrator: ${ORCH_ARN}
  API:          $(terraform -chdir="$DASH" output -raw api_base_url)
  Login (UI):   $(terraform -chdir="$DASH" output -raw cognito_hosted_ui_login_url)

Next:
  1. Create a user and put them in the 'operator' group (see docs: scripts/make-user.sh).
  2. cd frontend && npm install && npm run dev   ->  http://localhost:5173
DONE