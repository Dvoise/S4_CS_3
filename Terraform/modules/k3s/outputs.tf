output "server_instance_id" {
  value       = aws_instance.server.id
  description = "Open a shell with: aws ssm start-session --target <id>, then: sudo k3s kubectl get nodes"
}

output "server_private_ip" {
  value = aws_instance.server.private_ip
}

output "alb_dns_name" {
  value       = aws_lb.portal.dns_name
  description = "Public entry point of the portal (Traefik behind this ALB)"
}

output "token_parameter_name" {
  value = aws_ssm_parameter.k3s_token.name
}

output "node_pool_asg_names" {
  value = { for k, v in aws_autoscaling_group.pool : k => v.name }
}
