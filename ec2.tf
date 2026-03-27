resource "aws_instance" "app" {
  ami                    = "ami-0c7217cdde317cfec" # Ubuntu 22.04 LTS us-east-1
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.ec2.id]

  # No key_name — fully automated, no SSH needed

  user_data = templatefile("${path.module}/userdata.sh", {
    db_host = aws_db_instance.mysql.address
    db_user = var.db_username
    db_pass = var.db_password
    db_name = "bookstore"
  })

  depends_on = [aws_db_instance.mysql]

  root_block_device {
    volume_size = 20
    volume_type = "gp2"
  }

  tags = { Name = "epicbook-app" }
}
