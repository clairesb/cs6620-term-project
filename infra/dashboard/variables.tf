variable "region" {
  type    = string
  default = "us-east-1"
}

variable "project" {
  type    = string
  default = "cs6620-compliance"
}

variable "env" {
  type    = string
  default = "dev"
}

# Learner Lab forbids creating new IAM roles. Use the pre-existing LabRole for Lambda.
# After `terraform init`, run `aws sts get-caller-identity` and fill the account id into terraform.tfvars.
variable "lambda_execution_role_arn" {
  type        = string
  description = "ARN of the Lambda execution role. In Learner Lab this is arn:aws:iam::<account>:role/LabRole."
}

# Local dev URL + the eventual CloudFront URL get added as callback URLs.
variable "local_dev_url" {
  type    = string
  default = "http://localhost:5173/"
}

# Claire's audit S3 bucket. Leave empty to let the Lambda auto-resolve
# the name as audit-logs-<accountId>-<region> via STS. Set explicitly
# when integrating in a shared account whose bucket differs from the pattern.
variable "audit_bucket" {
  type    = string
  default = ""
}

variable "lambda_log_level" {
  type    = string
  default = "info"
}

# ARN of Claire's write-side orchestrator Lambda. When supplied, the
# POST /scans/run route is created on API Gateway and forwarded to this
# Lambda. Leave empty during development to leave the route unwired.
variable "orchestrator_lambda_arn" {
  type    = string
  default = ""
}

# function_name (not ARN) of the orchestrator Lambda. Used only when granting
# API Gateway invoke permission. If the ARN is supplied, this must be too.
variable "orchestrator_lambda_function_name" {
  type    = string
  default = ""
}
