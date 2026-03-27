resource "aws_db_instance" "mysql" {
  identifier        = "epicbook-mysql"
  engine            = "mysql"
  engine_version    = "8.0"
  instance_class    = "db.t3.micro"
  allocated_storage = 20
  storage_type      = "gp2"

  db_name  = "bookstore"
  username = var.db_username
  password = var.db_password

  publicly_accessible    = false
  skip_final_snapshot    = true
  multi_az               = false
  deletion_protection    = false

  vpc_security_group_ids = [aws_security_group.rds.id]
  db_subnet_group_name   = aws_db_subnet_group.rds.name

  tags = { Name = "epicbook-mysql" }
}
