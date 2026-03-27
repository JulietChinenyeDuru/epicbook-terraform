output "app_url" {
  description = "Public URL of the EpicBook application"
  value       = "http://${aws_eip.ec2_ip.public_ip}"
}

output "rds_endpoint" {
  description = "RDS MySQL endpoint (private)"
  value       = aws_db_instance.mysql.address
}

output "ec2_public_ip" {
  description = "Elastic IP of the EC2 instance"
  value       = aws_eip.ec2_ip.public_ip
}
