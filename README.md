# SimpleTimeService

A minimal microservice that returns the current timestamp and visitor IP address as JSON, deployed on AWS using Terraform with a Minikube + Envoy Gateway + Envoy Sidecar architecture.

## Architecture

```
                              AWS VPC (10.0.0.0/16)
    +-----------------------------------------------------------+
    |                                                           |
    |   Public Subnets                Private Subnets           |
    |   +------------------+          +----------------------+  |
    |   |                  |          |                      |  |
    |   |   +----------+   |  :30080  |   EC2 (Minikube)     |  |
    |   |   |   ALB    |---+----------+-->                   |  |
    |   |   |   :80    |   |          |   Envoy Gateway      |  |
    |   |   +----------+   |          |       |              |  |
    |   |                  |          |       v              |  |
    |   |   +----------+   |          |   +---------------+  |  |
    |   |   |   NAT    |<--+----------+-- | Pod (x2)      |  |  |
    |   |   | Gateway  |   |          |   | +-----------+ |  |  |
    |   |   +----------+   |          |   | |  Envoy    | |  |  |
    |   |                  |          |   | | Sidecar   | |  |  |
    |   +------------------+          |   | |  :8080    | |  |  |
    |                                 |   | +-----+-----+ |  |  |
    |                                 |   |       |       |  |  |
    |                                 |   | +-----v-----+ |  |  |
    |                                 |   | | FastAPI   | |  |  |
    |                                 |   | |  App      | |  |  |
    |                                 |   | |  :5000    | |  |  |
    |                                 |   | +-----------+ |  |  |
    |                                 |   +---------------+  |  |
    |                                 +----------------------+  |
    +-----------------------------------------------------------+

    Traffic: Client --> ALB :80 --> EC2 :30080 --> Envoy GW --> Envoy Sidecar :8080 --> App :5000
```

### Architecture Decision

**Why Minikube on EC2 with Envoy Gateway?**

This architecture was chosen to demonstrate a broad range of cloud-native skills within a minimal-cost footprint:

- **Minikube on EC2** — Provides a full Kubernetes environment on a single instance, keeping costs low (~$0.04/hr for `t3.medium`) while demonstrating K8s deployment, services, and the Gateway API.
- **Envoy Gateway (via Helm)** — Demonstrates the Kubernetes Gateway API standard with Envoy as the data plane. This is the modern replacement for Ingress controllers and shows awareness of current K8s networking patterns.
- **Envoy Sidecar Proxy** — Each application pod runs an Envoy sidecar alongside the app container. This demonstrates the sidecar pattern used in service meshes (Istio, Linkerd) for traffic management, observability, and header manipulation (e.g., `X-Forwarded-For`).
- **PersistentVolumes** — Envoy sidecar logs are written to a PV, demonstrating stateful storage in Kubernetes.
- **ALB + Private Subnet** — The EC2 instance runs in a private subnet (no public IP). The ALB in public subnets handles internet-facing traffic and routes to the EC2's NodePort. This satisfies the security requirement of compute in private subnets.

### Traffic Flow

1. Client → **ALB** (public subnet, port 80)
2. ALB → **EC2 NodePort** (private subnet, port 30080)
3. NodePort → **Envoy Gateway Proxy** (Minikube, Gateway API)
4. Gateway → **Envoy Sidecar** (port 8080, within the app pod)
5. Sidecar → **FastAPI App** (port 5000, localhost within the pod)

## Repository Structure

```
.
├── app/
│   ├── main.py                  # FastAPI application
│   ├── requirements.txt         # Python dependencies
│   └── Dockerfile               # Multi-stage, non-root container
├── k8s/
│   ├── envoy-configmap.yaml     # Envoy sidecar proxy configuration
│   ├── deployment.yaml          # App + Envoy sidecar pod spec
│   ├── service.yaml             # ClusterIP service
│   ├── pv.yaml                  # PersistentVolume + PVC
│   ├── gateway-class.yaml       # GatewayClass for Envoy Gateway
│   ├── gateway.yaml             # Gateway listener
│   ├── httproute.yaml           # HTTPRoute to app service
│   └── envoy-proxy-config.yaml  # EnvoyProxy NodePort config
├── terraform/
│   ├── backend-setup/           # One-time: S3 bucket for remote state + native locking
│   │   └── main.tf
│   ├── main.tf                  # Provider config, S3 backend
│   ├── variables.tf             # Input variables
│   ├── outputs.tf               # Output values (ALB DNS, etc.)
│   ├── terraform.tfvars         # Default variable values
│   ├── vpc.tf                   # VPC, subnets, IGW, NAT GW
│   ├── alb.tf                   # ALB, target group, listener
│   ├── ec2.tf                   # EC2 instance and security group
│   ├── iam.tf                   # IAM role and instance profile
│   └── userdata.sh              # EC2 bootstrap script
├── .github/
│   └── workflows/
│       └── docker-build.yml     # CI/CD pipeline
└── README.md
```

---

## Prerequisites

Before deploying, ensure you have the following installed:

| Tool | Version | Installation |
|------|---------|-------------|
| Terraform | >= 1.10.0 | [Install Terraform](https://developer.hashicorp.com/terraform/install) |
| AWS CLI | v2 | [Install AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) |
| Docker | >= 24.0 | [Install Docker](https://docs.docker.com/get-docker/) |
| Git | any | [Install Git](https://git-scm.com/downloads) |

You also need:
- An **AWS account** with permissions to create VPC, EC2, ALB, IAM resources.
- A **DockerHub account** for publishing the container image.

---

## Deployment Instructions

### Step 1: Clone the Repository

```bash
git clone https://github.com/YOUR_USERNAME/simpletimeservice.git
cd simpletimeservice
```

### Step 2: Build and Push the Docker Image

```bash
cd app

# Build the image
docker build -t YOUR_DOCKERHUB_USER/simpletimeservice:latest .

# Verify it runs as non-root
docker run --rm YOUR_DOCKERHUB_USER/simpletimeservice:latest whoami
# Should output: appuser

# Test locally
docker run -d -p 5000:5000 YOUR_DOCKERHUB_USER/simpletimeservice:latest
curl http://localhost:5000
# Should return: {"ip":"172.17.0.1","timestamp":"2026-04-08T..."}

# Push to DockerHub
docker login
docker push YOUR_DOCKERHUB_USER/simpletimeservice:latest

cd ..
```

### Step 3: Configure AWS Credentials

Configure your AWS credentials using one of these methods:

```bash
# Option A: AWS CLI configure
aws configure
# Enter your Access Key ID, Secret Access Key, and region (us-east-1)

# Option B: Environment variables
export AWS_ACCESS_KEY_ID="your-access-key"
export AWS_SECRET_ACCESS_KEY="your-secret-key"
export AWS_DEFAULT_REGION="us-east-1"

# Option C: AWS SSO (recommended for organizations)
aws sso login --profile your-profile
export AWS_PROFILE=your-profile
```

> **IMPORTANT:** Never commit AWS credentials to the repository.

### Step 4: Set Up Remote State Backend (One-time)

The project uses an **S3 bucket** for remote state storage with **native S3 locking** (`use_lockfile = true`, available since Terraform 1.10 — no DynamoDB needed). This must be bootstrapped first:

```bash
cd terraform/backend-setup

# Initialize and create the S3 bucket
terraform init
terraform apply

cd ..
```

This creates:
- **S3 bucket** (versioned, encrypted, all public access blocked) for storing `.tfstate`
- **Native S3 locking** via `.tflock` file — prevents concurrent state modifications

The bucket name is already configured in `terraform/main.tf`. If using a different AWS account, update the `bucket` value in both `backend-setup/main.tf` and `terraform/main.tf`.

> **Note:** The `backend-setup/` uses local state intentionally — it only manages the S3 bucket. The main infrastructure state is stored remotely in S3.

### Step 5: Deploy Infrastructure with Terraform

```bash
cd terraform

# Update terraform.tfvars with your DockerHub image
# Edit the docker_image value:
#   docker_image = "YOUR_DOCKERHUB_USER/simpletimeservice:latest"

# Initialize Terraform (will configure S3 backend)
terraform init

# Review the plan
terraform plan -out=tfplan

# Deploy
terraform apply "tfplan"
```

Terraform will output the ALB DNS name upon completion:

```
Outputs:

alb_dns_name = "simpletimeservice-alb-123456789.us-east-1.elb.amazonaws.com"
app_url      = "http://simpletimeservice-alb-123456789.us-east-1.elb.amazonaws.com"
```

### Step 6: Verify the Deployment

> **Note:** The EC2 instance needs ~10 minutes after creation to fully bootstrap Minikube, install Envoy Gateway via Helm, and deploy the application. The ALB health checks will show the target as unhealthy until bootstrap completes.

```bash
# Wait a few minutes, then test
curl http://$(terraform output -raw alb_dns_name)
```

Expected response:
```json
{
  "timestamp": "2026-04-08T12:34:56.789012+00:00",
  "ip": "203.0.113.42"
}
```

### Step 7: Debugging (if needed)

Use AWS Systems Manager Session Manager to SSH into the EC2 instance (no key pair or bastion needed):

```bash
aws ssm start-session --target $(terraform output -raw ec2_instance_id)

# Once connected, check bootstrap logs:
sudo cat /var/log/userdata.log

# Check Minikube status:
sudo -u kubeuser minikube status

# Check pods:
sudo -u kubeuser kubectl get pods -A

# Check gateway:
sudo -u kubeuser kubectl get gateway,httproute -A
```

### Step 8: Tear Down (IMPORTANT — avoid ongoing charges)

Tear down in reverse order — **main infrastructure first, then the backend bucket**.

```bash
# -------------------------------------------------------
# Step 8a: Destroy the main infrastructure
# -------------------------------------------------------
cd terraform
terraform destroy
# Confirm with 'yes' — this removes VPC, EC2, ALB, NAT GW, etc.

# -------------------------------------------------------
# Step 8b: Destroy the S3 backend bucket
# -------------------------------------------------------
cd backend-setup

# First, empty the bucket (versioned objects must be removed)
aws s3api list-object-versions \
  --bucket simpletimeservice-tfstate \
  --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}' \
  --output json | \
aws s3api delete-objects \
  --bucket simpletimeservice-tfstate \
  --delete file:///dev/stdin 2>/dev/null || true

# Also remove delete markers
aws s3api list-object-versions \
  --bucket simpletimeservice-tfstate \
  --query '{Objects: DeleteMarkers[].{Key:Key,VersionId:VersionId}}' \
  --output json | \
aws s3api delete-objects \
  --bucket simpletimeservice-tfstate \
  --delete file:///dev/stdin 2>/dev/null || true

# Remove the prevent_destroy lifecycle and destroy
# Edit backend-setup/main.tf: remove or comment out the lifecycle { prevent_destroy = true } block
# Then:
terraform destroy
# Confirm with 'yes' — this removes the S3 bucket
```

> **Why two stages?** The S3 bucket holds the main Terraform state. If you destroy the bucket first, you lose the state and can't cleanly destroy the main infrastructure. Always destroy main infrastructure first.

This will remove **all** AWS resources created by this project.

---

## Extra Credit Features Implemented

| Feature | Details |
|---------|---------|
| Remote State Backend | S3 with native state locking (`use_lockfile`) — no DynamoDB needed |
| Envoy Sidecar Proxy | Each pod runs Envoy as a sidecar for traffic proxying and header manipulation |
| Envoy Gateway (Helm) | Kubernetes Gateway API implementation as cluster ingress |
| Resource Limits | CPU and memory requests/limits on all containers |
| Health Checks | Liveness and readiness probes on both app and Envoy sidecar |
| PersistentVolumes | Envoy logs written to a PV for persistence |
| CI/CD Pipeline | GitHub Actions workflow for automated image builds |
| Non-root Container | Application runs as `appuser` (verified in CI) |
| SSM Session Manager | Secure debugging access without SSH keys or bastion hosts |
| Multi-stage Dockerfile | Minimal final image with no build dependencies |

---

## Estimated Costs

| Resource | Cost |
|----------|------|
| t3.medium EC2 | ~$0.042/hr |
| NAT Gateway | ~$0.045/hr |
| ALB | ~$0.023/hr |
| S3 (state bucket) | ~$0.001/mo |
| **Total** | **~$0.11/hr (~$2.64/day)** |

> **Remember to run the full tear down (Step 8) when done testing to avoid charges.**

---

## Application Details

**SimpleTimeService** is a Python FastAPI application served by Uvicorn. It exposes two endpoints:

- `GET /` — Returns JSON with `timestamp` (UTC ISO format) and `ip` (client IP via `X-Forwarded-For`)
- `GET /health` — Health check endpoint returning `{"status": "healthy"}`