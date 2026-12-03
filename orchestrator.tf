# ---------------------------------------------------------------- Orchestrator Lambda
# WRITE side of the compliance loop: POST /scans/run -> this Lambda -> scanner ALB.
# Code lives in orchestrator/main.py (Python 3.12, stdlib only, no layers needed).
#
# Networking: the ALB is internet-facing (see aws_security_group.alb), so this
# Lambda deliberately runs OUTSIDE the VPC. That avoids ENI cold-start penalty and
# needs no NAT / VPC endpoints for the Lambda itself.
#
# IAM: Learner Lab forbids creating roles, so we reuse LabRole (data.aws_iam_role.lab,
# declared in main_claire_test.tf). Outside Learner Lab, create a dedicated role with
# AWSLambdaBasicExecutionRole instead - this function needs no other permissions.

variable "orchestrator_log_retention_days" {
  description = "CloudWatch retention for the orchestrator log group"
  type        = number
  default     = 7
}

data "archive_file" "orchestrator" {
  type        = "zip"
  source_file = "${path.module}/orchestrator/main.py" # only the handler; tests/schemata stay out of the package
  output_path = "${path.module}/.build/orchestrator.zip"
}

resource "aws_cloudwatch_log_group" "orchestrator" {
  name              = "/aws/lambda/orchestrator"
  retention_in_days = var.orchestrator_log_retention_days
}

resource "aws_lambda_function" "orchestrator" {
  function_name = "orchestrator"
  role          = data.aws_iam_role.lab.arn
  runtime       = "python3.12"
  handler       = "main.handler"

  filename         = data.archive_file.orchestrator.output_path
  source_code_hash = data.archive_file.orchestrator.output_base64sha256

  # API Gateway HTTP APIs cut integrations off at 30s. The handler's own upstream
  # timeout is 25s, so it can return a clean 502 before the Lambda itself is killed.
  timeout     = 29
  memory_size = 256

  environment {
    variables = {
      SCANNER_ALB_DNS = aws_lb.main.dns_name
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.orchestrator.name
  }

  depends_on = [aws_ecs_service.svc]
}

# Feed these into infra/dashboard (scripts/deploy.sh does it for you).
output "orchestrator_lambda_arn" {
  value = aws_lambda_function.orchestrator.arn
}

output "orchestrator_lambda_function_name" {
  value = aws_lambda_function.orchestrator.function_name
}

# Thanks, Claude!