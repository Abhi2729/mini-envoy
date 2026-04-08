# -------------------------------------------------------
# EC2 Security Group
# -------------------------------------------------------
resource "aws_security_group" "ec2" {
  name_prefix = "${var.project_name}-ec2-"
  description = "Allow ALB traffic to EC2 NodePort and outbound internet"
  vpc_id      = aws_vpc.main.id

  # Allow traffic from ALB on the NodePort
  ingress {
    description     = "NodePort from ALB"
    from_port       = var.node_port
    to_port         = var.node_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  # All outbound (needed for NAT → internet to pull images/charts)
  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.project_name}-ec2-sg" }

  lifecycle {
    create_before_destroy = true
  }
}

# -------------------------------------------------------
# EC2 Instance - Minikube Host
# -------------------------------------------------------
resource "aws_instance" "minikube" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private[0].id
  vpc_security_group_ids = [aws_security_group.ec2.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2.name
  key_name               = var.key_pair_name != "" ? var.key_pair_name : null

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true
  }

  user_data_base64 = base64gzip(
    replace(
      replace(
        file("${path.module}/userdata.sh"),
        "__DOCKER_IMAGE__", var.docker_image
      ),
      "__NODE_PORT__", tostring(var.node_port)
    )
  )

  tags = { Name = "${var.project_name}-minikube" }

  # Give enough time for Minikube + Helm to initialize
  timeouts {
    create = "15m"
  }
}