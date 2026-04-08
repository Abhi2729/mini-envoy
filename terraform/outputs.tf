output "alb_dns_name" {
  description = "DNS name of the ALB - use this to access SimpleTimeService"
  value       = aws_lb.main.dns_name
}

output "app_url" {
  description = "Full URL to access the application"
  value       = "http://${aws_lb.main.dns_name}"
}

output "ec2_instance_id" {
  description = "EC2 instance ID (use with SSM Session Manager for debugging)"
  value       = aws_instance.minikube.id
}

output "vpc_id" {
  description = "VPC ID"
  value       = aws_vpc.main.id
}
