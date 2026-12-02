output "db_private_ip" {
  value       = aws_instance.mysql_db.private_ip
  description = "Private IP of the MySQL instance - use this to connect from web servers, the portal and Lambdas"
}

output "data_volume_id" {
  value       = aws_ebs_volume.db_data.id
  description = "Persistent EBS volume holding the MySQL data"
}
