# Security group for all k3s nodes (server + worker pools). Node-to-node and ALB rules live in the k3s module.
resource "aws_security_group" "k3s_sg" {
  name        = "k3s_sg"
  description = "k3s nodes"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_egress_rule" "k3s_all_out" {
  security_group_id = aws_security_group.k3s_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Portal pods (SNATed to the node IP) may reach MySQL
resource "aws_vpc_security_group_ingress_rule" "db_from_k3s" {
  security_group_id            = aws_security_group.db_sg.id
  referenced_security_group_id = aws_security_group.k3s_sg.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

output "k3s_sg_id" {
  value = aws_security_group.k3s_sg.id
}
