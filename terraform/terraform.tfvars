# -------------------------------------------------------
# SimpleTimeService - Terraform Variables
# -------------------------------------------------------
# Update docker_image to your published DockerHub image.
# All other values have sensible defaults.
# -------------------------------------------------------

aws_region    = "us-east-1"
project_name  = "simpletimeservice"
instance_type = "t3.medium"
docker_image  = "abhishekdj/simpletimeservice:latest"
node_port     = 30080
key_pair_name = ""
