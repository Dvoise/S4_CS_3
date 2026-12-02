data "aws_subnet" "db" {
  id = var.private_subnet_blue_id
}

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

resource "aws_ebs_volume" "db_data" {
  availability_zone = data.aws_subnet.db.availability_zone
  size              = var.data_volume_size_gb
  type              = "gp3"
  encrypted         = true

  tags = {
    Name       = "mysql-data"
    Persistent = "true"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_instance" "mysql_db" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  subnet_id                   = var.private_subnet_blue_id
  vpc_security_group_ids      = [var.db_sg_id]
  iam_instance_profile        = aws_iam_instance_profile.db_profile.name
  user_data_replace_on_change = true #keeps data

  metadata_options {
    http_tokens = "required" # IMDSv2 only
  }

  user_data = templatefile("${path.module}/user_data.sh.tpl", {
    volume_id_nodash      = replace(aws_ebs_volume.db_data.id, "-", "")
    schema_b64            = base64encode(file("${path.module}/schema.sql"))
    db_name               = var.db_name
    db_username           = var.db_username
    db_password           = var.db_password
    lifecycle_db_password = var.lifecycle_db_password
    soar_db_password      = var.soar_db_password
    grafana_db_password   = var.grafana_db_password
  })

  tags = {
    Name = "self-managed-mysql"
  }
}

resource "aws_volume_attachment" "db_data" {
  device_name                    = "/dev/sdf"
  volume_id                      = aws_ebs_volume.db_data.id
  instance_id                    = aws_instance.mysql_db.id
  stop_instance_before_detaching = true
}

resource "aws_iam_role" "db_ssm_role" {
  name = "db-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "db_ssm" {
  role       = aws_iam_role.db_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "db_profile" {
  name = "db-ssm-profile"
  role = aws_iam_role.db_ssm_role.name
}
