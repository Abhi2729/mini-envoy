variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Project name used for resource naming and tagging"
  type        = string
  default     = "simpletimeservice"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for public subnets"
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for private subnets"
  type        = list(string)
  default     = ["10.0.10.0/24", "10.0.20.0/24"]
}

variable "instance_type" {
  description = "EC2 instance type for the Minikube host"
  type        = string
  default     = "t3.medium"
}

variable "docker_image" {
  description = "Docker image for SimpleTimeService (e.g. dockerhub_user/simpletimeservice:latest)"
  type        = string
}

variable "node_port" {
  description = "NodePort exposed by Envoy Gateway on the EC2 instance"
  type        = number
  default     = 30080
}

variable "key_pair_name" {
  description = "Name of an existing EC2 key pair for SSH access (optional, for debugging)"
  type        = string
  default     = ""
}
