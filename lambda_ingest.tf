# I had the autocomplete machine spin this up
# ---------------------------------------------------------------- S3 -> Postgres ingest Lambda
# Build the zip first:  ./build_lambda.sh

resource "aws_cloudwatch_log_group" "ingest" {
  name              = "/aws/lambda/audit-ingest"
  retention_in_days = 14
}

resource "aws_lambda_function" "ingest" {
  function_name = "audit-ingest"
  role          = data.aws_iam_role.lab.arn # Learner Lab: can't create roles
  runtime       = "python3.12"
  handler       = "ingest.handler"
  architectures = ["x86_64"]
  timeout       = 30
  memory_size   = 256

  filename         = "${path.module}/lambda.zip"
  source_code_hash = filebase64sha256("${path.module}/lambda.zip")

  # Same private subnets + SG the RDS ingress rule already allows.
  # S3 reads go through your S3 gateway endpoint; no NAT needed for that.
  vpc_config {
    subnet_ids         = aws_subnet.private[*].id
    security_group_ids = [aws_security_group.svc.id]
  }

  environment {
    variables = {
      DB_HOST     = aws_db_instance.postgres.address
      DB_PORT     = tostring(aws_db_instance.postgres.port)
      DB_NAME     = aws_db_instance.postgres.db_name
      DB_USER     = aws_db_instance.postgres.username
      DB_PASSWORD = random_password.db.result
    }
  }

  # Tables must exist before anything can be ingested
  depends_on = [
    aws_cloudwatch_log_group.ingest,
    terraform_data.db_migrate,
  ]
}

resource "aws_lambda_permission" "s3_invoke" {
  statement_id   = "AllowS3Invoke"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.ingest.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = "arn:aws:s3:::${local.audit_bucket}"
  source_account = data.aws_caller_identity.me.account_id
}

# The bucket is created via CLI (terraform_data), so attach the notification by name.
# Only keys ending in -response.json fire the Lambda; request files are ignored.
resource "aws_s3_bucket_notification" "audit" {
  bucket = local.audit_bucket

  lambda_function {
    lambda_function_arn = aws_lambda_function.ingest.arn
    events              = ["s3:ObjectCreated:*"]
    filter_suffix       = "-response.json"
  }

  depends_on = [
    aws_lambda_permission.s3_invoke,
    terraform_data.audit_bucket,
    terraform_data.audit_bucket_hardening,
  ]
}

output "ingest_lambda" {
  value = aws_lambda_function.ingest.function_name
}