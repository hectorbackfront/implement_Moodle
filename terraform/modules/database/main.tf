# TODO: Consider enabling multi-AZ and encryption for production use

resource "aws_db_parameter_group" "this" {
  name        = "${var.name_prefix}-pg15"
  family      = "postgres15"
  description = "Moodle RDS parameter group - SSL desabilitado para o Learner Lab"

  parameter {
    name         = "rds.force_ssl"
    value        = "0"
    apply_method = "pending-reboot"
  }

  tags = {
    Name = "${var.name_prefix}-pg15"
  }
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-db-subnet-group"
  subnet_ids = var.private_subnet_ids

  tags = {
    Name = "${var.name_prefix}-db-subnet-group"
  }
}

resource "aws_db_instance" "this" {
  identifier        = "${var.name_prefix}-db"
  engine            = "postgres"
  engine_version    = "15"
  instance_class    = "db.t3.micro"
  allocated_storage = 20
  storage_type      = "gp2"

  db_name  = var.db_name
  username = var.db_user
  password = var.db_password

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.sg_db_id]
  publicly_accessible    = false
  skip_final_snapshot    = true
  parameter_group_name   = aws_db_parameter_group.this.name

  tags = {
    Name = "${var.name_prefix}-db"
  }
}
