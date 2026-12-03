# ---------------------------------------------------------------- DB schema migration

# Used by the migration task (and the bastion, if you add one).
# Egress is limited to Postgres inside the VPC plus HTTPS out (image pull, logs, SSM).
# Uses the VPC CIDR instead of the RDS security group to avoid a dependency cycle.
resource "aws_security_group" "bastion" {
  name   = "db-bastion"
  vpc_id = aws_vpc.main.id

  egress {
    description = "Postgres inside the VPC"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.main.cidr_block]
  }

  egress {
    description = "HTTPS out (Docker Hub, CloudWatch, SSM)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_cloudwatch_log_group" "db_migrate" {
  name              = "/ecs/db-migrate"
  retention_in_days = 14
}

resource "aws_ecs_task_definition" "db_migrate" {
  family                   = "db-migrate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = data.aws_iam_role.lab.arn
  task_role_arn            = data.aws_iam_role.lab.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name      = "psql"
    image     = "postgres:16"
    essential = true
    command   = ["sh", "-c", "echo \"$SQL_B64\" | base64 -d | psql -v ON_ERROR_STOP=1"]

    environment = [
      { name = "PGHOST",     value = aws_db_instance.postgres.address },
      { name = "PGPORT",     value = tostring(aws_db_instance.postgres.port) },
      { name = "PGUSER",     value = aws_db_instance.postgres.username },
      { name = "PGPASSWORD", value = random_password.db.result },
      { name = "PGDATABASE", value = aws_db_instance.postgres.db_name },
      { name = "PGSSLMODE",  value = "require" },
      { name = "SQL_B64",    value = base64encode(file("${path.module}/schema.sql")) },
    ]

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.db_migrate.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "migrate"
      }
    }
  }])
}

# Runs once the DB exists, and again whenever schema.sql changes
resource "terraform_data" "db_migrate" {
  triggers_replace = {
    db_instance = aws_db_instance.postgres.id
    schema_hash = filesha256("${path.module}/schema.sql")
  }

  depends_on = [
    aws_db_instance.postgres,
    aws_security_group.rds,
    aws_nat_gateway.main,
    aws_route_table_association.private,
  ]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = { AWS_DEFAULT_REGION = var.region }
    command     = <<-EOT
      set -euo pipefail

      TASK_ARN=$(aws ecs run-task \
        --cluster ${aws_ecs_cluster.main.name} \
        --launch-type FARGATE \
        --task-definition ${aws_ecs_task_definition.db_migrate.arn} \
        --network-configuration "awsvpcConfiguration={subnets=[${join(",", aws_subnet.private[*].id)}],securityGroups=[${aws_security_group.svc.id}],assignPublicIp=DISABLED}" \
        --query 'tasks[0].taskArn' --output text)

      if [ -z "$TASK_ARN" ] || [ "$TASK_ARN" = "None" ]; then
        echo "run-task did not start a task (check subnets, SG, and cluster)." >&2
        exit 1
      fi
      echo "Migration task: $TASK_ARN"

      aws ecs wait tasks-stopped --cluster ${aws_ecs_cluster.main.name} --tasks "$TASK_ARN"

      EXIT_CODE=$(aws ecs describe-tasks \
        --cluster ${aws_ecs_cluster.main.name} --tasks "$TASK_ARN" \
        --query 'tasks[0].containers[0].exitCode' --output text)

      if [ "$EXIT_CODE" != "0" ]; then
        echo "Migration failed (exit code $EXIT_CODE). Last log lines:" >&2
        aws logs tail /ecs/db-migrate --since 10m >&2 || true
        exit 1
      fi
      echo "Schema applied successfully."
    EOT
  }
}