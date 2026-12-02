data "aws_region" "current" {}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}


resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "aws_ssm_parameter" "k3s_token" {
  name  = "/${var.name_prefix}/k3s/token"
  type  = "SecureString"
  value = random_password.k3s_token.result
}

resource "aws_iam_role" "node" {
  name = "${var.name_prefix}-k3s-node-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_ssm" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "node_read_token" {
  name = "read-k3s-token"
  role = aws_iam_role.node.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:GetParameter"]
      Resource = aws_ssm_parameter.k3s_token.arn
    }]
  })
}

resource "aws_iam_instance_profile" "node" {
  name = "${var.name_prefix}-k3s-node-profile"
  role = aws_iam_role.node.name
}

# ------------------------------------------------------------------ micro-segmentation: node-to-node rules (ports, not "allow all")
resource "aws_vpc_security_group_ingress_rule" "k3s_api" {
  security_group_id            = var.k3s_sg_id
  referenced_security_group_id = var.k3s_sg_id
  from_port                    = 6443
  to_port                      = 6443
  ip_protocol                  = "tcp"
  description                  = "agents to k3s API server"
}

resource "aws_vpc_security_group_ingress_rule" "k3s_kubelet" {
  security_group_id            = var.k3s_sg_id
  referenced_security_group_id = var.k3s_sg_id
  from_port                    = 10250
  to_port                      = 10250
  ip_protocol                  = "tcp"
  description                  = "kubelet"
}

resource "aws_vpc_security_group_ingress_rule" "k3s_flannel" {
  security_group_id            = var.k3s_sg_id
  referenced_security_group_id = var.k3s_sg_id
  from_port                    = 8472
  to_port                      = 8472
  ip_protocol                  = "udp"
  description                  = "flannel VXLAN (pod network)"
}

resource "aws_vpc_security_group_ingress_rule" "k3s_nodeport_from_alb" {
  security_group_id            = var.k3s_sg_id
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = 30080
  to_port                      = 30080
  ip_protocol                  = "tcp"
  description                  = "ALB to Traefik NodePort"
}

resource "aws_vpc_security_group_ingress_rule" "k3s_node_exporter" {
  security_group_id            = var.k3s_sg_id
  referenced_security_group_id = var.monitoring_sg_id
  from_port                    = 9100
  to_port                      = 9100
  ip_protocol                  = "tcp"
  description                  = "Prometheus scraping node_exporter"
}

# ------------------------------------------------------------------ portal ALB
resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-portal-alb-sg"
  description = "Portal ALB"
  vpc_id      = var.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  for_each          = toset(var.allowed_ingress_cidrs)
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_nodes" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = var.k3s_sg_id
  from_port                    = 30080
  to_port                      = 30080
  ip_protocol                  = "tcp"
}

resource "aws_lb" "portal" {
  name               = "${var.name_prefix}-portal-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.public_subnet_ids
}

resource "aws_lb_target_group" "traefik" {
  name                 = "${var.name_prefix}-traefik-tg"
  port                 = 30080
  protocol             = "HTTP"
  vpc_id               = var.vpc_id
  deregistration_delay = 30

  health_check {
    path                = "/"
    matcher             = "200-499" # Traefik answers 404 when no Ingress matches; any answer means the node is alive
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.portal.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.traefik.arn
  }
}

# ------------------------------------------------------------------ control plane (single server)
resource "aws_instance" "server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.server_instance_type
  subnet_id              = var.private_subnet_ids[0]
  vpc_security_group_ids = [var.k3s_sg_id]
  iam_instance_profile   = aws_iam_instance_profile.node.name

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1          # pods cannot reach the instance metadata
  }

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  user_data = templatefile("${path.module}/user_data_server.sh.tpl", {
    region      = data.aws_region.current.name
    token_param = aws_ssm_parameter.k3s_token.name
    k3s_version = var.k3s_version
  })

  tags = {
    Name = "${var.name_prefix}-k3s-server"
    Role = "k3s-server"
  }

  # Replacing the server rebuilds the cluster. Do it deliberately: terraform apply -replace=...
  lifecycle {
    ignore_changes = [ami, user_data]
  }
}

# ------------------------------------------------------------------ worker node pools
resource "aws_launch_template" "pool" {
  for_each      = var.node_pools
  name_prefix   = "${var.name_prefix}-k3s-${each.key}-"
  image_id      = data.aws_ami.ubuntu.id
  instance_type = each.value.instance_type

  iam_instance_profile {
    name = aws_iam_instance_profile.node.name
  }

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  network_interfaces {
    associate_public_ip_address = false
    security_groups             = [var.k3s_sg_id]
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size = 20
      volume_type = "gp3"
      encrypted   = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data_agent.sh.tpl", {
    region      = data.aws_region.current.name
    token_param = aws_ssm_parameter.k3s_token.name
    k3s_version = var.k3s_version
    server_ip   = aws_instance.server.private_ip
    pool        = each.key
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.name_prefix}-k3s-${each.key}"
      Role = "k3s-agent"
      Pool = each.key
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "pool" {
  for_each                  = var.node_pools
  name                      = "${var.name_prefix}-k3s-${each.key}"
  min_size                  = each.value.min
  max_size                  = each.value.max
  desired_capacity          = each.value.desired
  vpc_zone_identifier       = var.private_subnet_ids
  target_group_arns         = each.value.attach_to_alb ? [aws_lb_target_group.traefik.arn] : []
  health_check_type         = each.value.attach_to_alb ? "ELB" : "EC2"
  health_check_grace_period = 300

  launch_template {
    id      = aws_launch_template.pool[each.key].id
    version = aws_launch_template.pool[each.key].latest_version
  }

  tag {
    key                 = "Name"
    value               = "${var.name_prefix}-k3s-${each.key}"
    propagate_at_launch = true
  }
}
