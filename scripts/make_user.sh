#!/usr/bin/env bash
# Create a Cognito user and add them to a group.
#   ./scripts/make_user.sh demo@example.com 'TempPassw0rd!' operator
# Groups: reviewer (read-only) | operator (can run scans) | admin
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMAIL="${1:?email}"; PASSWORD="${2:?password (min 8, upper+lower+number)}"; GROUP="${3:-operator}"
POOL="$(terraform -chdir="$ROOT_DIR/infra/dashboard" output -raw cognito_user_pool_id)"

aws cognito-idp admin-create-user --user-pool-id "$POOL" --username "$EMAIL" \
  --user-attributes Name=email,Value="$EMAIL" Name=email_verified,Value=true \
  --message-action SUPPRESS >/dev/null
# Permanent password so the first login skips the forced-change challenge.
aws cognito-idp admin-set-user-password --user-pool-id "$POOL" --username "$EMAIL" \
  --password "$PASSWORD" --permanent
aws cognito-idp admin-add-user-to-group --user-pool-id "$POOL" --username "$EMAIL" --group-name "$GROUP"
echo "created $EMAIL in group '$GROUP', user pool: '$POOL'"
# Thanks, Claude!