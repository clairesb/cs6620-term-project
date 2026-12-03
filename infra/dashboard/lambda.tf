# Dashboard-API Lambda — the READ side of the compliance loop.
# Reads Claire's audit-log S3 bucket and reshapes records into the
# scan + finding JSON shape the React dashboard expects.
# Handler code lives in dashboard-api/index.mjs.
#
# This is deliberately NOT called "orchestrator". The compliance loop has
# two Lambdas with different responsibilities:
#   - WRITE side (owned by Claire): triggers scans. EventBridge cron or
#     dashboard button -> hits ALB -> ECS scanner runs -> audit written to S3.
#   - READ side (this file): serves GET /scans, GET /scans/*/findings/*,
#     POST /scans/*/export by reading the audit bucket.
#
# Execution role is the pre-existing Learner Lab "LabRole" (which already
# grants S3 read + STS GetCallerIdentity on the lab account), because
# Learner Lab forbids creating new IAM roles.

data "archive_file" "dashboard_api" {
  type        = "zip"
  source_dir  = "${path.module}/dashboard-api"
  output_path = "${path.module}/.build/dashboard-api.zip"
}

resource "aws_cloudwatch_log_group" "dashboard_api" {
  name              = "/aws/lambda/${local.name_prefix}-dashboard-api"
  retention_in_days = 7
}

resource "aws_lambda_function" "stub_api" {
  # Terraform resource name is kept as "stub_api" so existing API Gateway
  # integrations (apigateway.tf) + state entries don't need renaming. The
  # deployed Lambda has a descriptive function_name below.
  function_name = "${local.name_prefix}-dashboard-api"
  role          = var.lambda_execution_role_arn
  runtime       = "nodejs20.x"
  handler       = "index.handler"

  filename         = data.archive_file.dashboard_api.output_path
  source_code_hash = data.archive_file.dashboard_api.output_base64sha256

  timeout     = 15
  memory_size = 256

  environment {
    variables = {
      # Leave AUDIT_BUCKET empty to auto-resolve to
      # audit-logs-<accountId>-<region> via STS (matches Claire's main.tf local).
      AUDIT_BUCKET = var.audit_bucket
      LOG_LEVEL    = var.lambda_log_level
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.dashboard_api.name
  }
}
