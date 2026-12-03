# ---------------------------------------------------------------- RDS (PostgreSQL)
resource "random_password" "db" {
  length  = 16
  special = false
}

resource "aws_security_group" "rds" {
  name   = "rds-postgres"
  vpc_id = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL from ECS services"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.svc.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_db_subnet_group" "main" {
  name       = "compliance-audit-db-subnet-group"
  subnet_ids = aws_subnet.private[*].id

  tags = {
    Name = "compliance-audit-db-subnet-group"
  }
}

resource "aws_db_instance" "postgres" {
  identifier             = "compliance-audit-db"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  storage_type           = "gp2"
  db_name                = "compliance_audit"
  username               = "audit_admin"
  password               = random_password.db.result
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  skip_final_snapshot    = true
  multi_az               = false

  tags = {
    Name = "compliance-audit-postgres"
  }
}

output "rds_endpoint" {
  value = aws_db_instance.postgres.endpoint
}

output "rds_password" {
  value     = random_password.db.result
  sensitive = true
}
