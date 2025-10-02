# Vorpal Remote Build Guide

This guide explains how to set up and use Vorpal's distributed build system to execute builds on remote workers.

## Overview

Vorpal is a distributed build system composed of three main services:

- **Agent**: Prepares build artifacts (filesystem/sandbox operations close to the workload)
- **Registry**: Persists artifacts and metadata (can be backed by S3)
- **Worker**: Executes build steps in isolated environments

These services communicate over gRPC with TLS authentication. You can run services locally for development or deploy them remotely for distributed builds.

## Architecture

```
┌─────────────┐
│  CLI/Client │
└──────┬──────┘
       │
       ├──────────────┐
       │              │
       ▼              ▼
┌──────────┐   ┌──────────┐
│  Agent   │   │ Registry │
└──────────┘   └──────────┘
       │              │
       │              │
       ▼              ▼
┌──────────┐   ┌──────────┐
│  Worker  │◄──┤  Store   │
└──────────┘   └──────────┘
```

## Quick Start: Local Development

### 1. Generate Keys (One-time Setup)

```bash
vorpal system keys generate
```

This creates TLS certificates in `/var/lib/vorpal/key/`:
- `ca.pem` - CA certificate
- `service.pem` - Service certificate
- `service.key` - Service private key
- `service.secret` - Service authentication token

### 2. Start Services Locally

Start all services on the default port (23151):

```bash
vorpal services start
```

This starts agent, registry, and worker services on `https://localhost:23151`.

Options:
- `--port <PORT>` - Change the port (default: 23151)
- `--services <SERVICES>` - Select which services to run (default: "agent,registry,worker")
- `--registry-backend <BACKEND>` - Storage backend: "local" or "s3" (default: "local")
- `--registry-backend-s3-bucket <BUCKET>` - S3 bucket name (required if using S3 backend)

Examples:

```bash
# Start only registry service
vorpal services start --services registry

# Start with S3 backend
vorpal services start --registry-backend s3 --registry-backend-s3-bucket my-vorpal-bucket

# Start on custom port
vorpal services start --port 8080
```

### 3. Build an Artifact

Once services are running, build your project:

```bash
vorpal artifact make "vorpal" .
```

The CLI will automatically connect to `https://localhost:23151` for agent, registry, and worker services.

## Remote Build Setup

### Architecture Options

You can deploy Vorpal services in several configurations:

#### Option 1: Centralized Registry with Remote Workers

```
┌─────────────┐
│ Local CLI   │
└──────┬──────┘
       │
       │ https://registry.example.com:23151
       │
       ▼
┌──────────────────────────────────┐
│     Central Registry Server      │
│  ┌────────┐      ┌──────────┐   │
│  │ Agent  │      │ Registry │   │
│  └────────┘      └──────────┘   │
└───────────────────┬──────────────┘
                    │
        ┌───────────┼───────────┐
        │           │           │
        ▼           ▼           ▼
┌──────────┐  ┌──────────┐  ┌──────────┐
│ Worker 1 │  │ Worker 2 │  │ Worker 3 │
│ (Linux)  │  │ (macOS)  │  │ (ARM64)  │
└──────────┘  └──────────┘  └──────────┘
```

#### Option 2: Fully Distributed

```
┌─────────────┐
│ Local CLI   │
└──────┬──────┘
       │
       ├────────────────┬────────────────┐
       │                │                │
       ▼                ▼                ▼
┌──────────┐      ┌──────────┐    ┌──────────┐
│  Agent   │      │ Registry │    │  Worker  │
│ Server 1 │      │ Server 2 │    │ Server 3 │
└──────────┘      └──────────┘    └──────────┘
```

### Step-by-Step Remote Setup

#### 1. Deploy Registry Server

On your registry server (e.g., `registry.example.com`):

```bash
# Generate keys
vorpal system keys generate

# Start registry and agent services
vorpal services start --services agent,registry --port 23151
```

For production with S3 backend:

```bash
# Configure AWS credentials
export AWS_ACCESS_KEY_ID="your-access-key"
export AWS_SECRET_ACCESS_KEY="your-secret-key"
export AWS_DEFAULT_REGION="us-east-1"

# Start with S3 backend
vorpal services start \
  --services agent,registry \
  --port 23151 \
  --registry-backend s3 \
  --registry-backend-s3-bucket your-vorpal-artifacts
```

#### 2. Deploy Worker Nodes

On each worker machine:

```bash
# Copy keys from registry server
scp registry.example.com:/var/lib/vorpal/key/* /var/lib/vorpal/key/

# Start worker service pointing to registry
vorpal services start \
  --services worker \
  --port 23151
```

Workers must have:
- Network access to the registry server
- The same TLS certificates and service secret
- Appropriate build tools for their target system

#### 3. Configure Client

On your local development machine, specify remote services when building:

```bash
vorpal artifact make \
  --agent https://registry.example.com:23151 \
  --registry https://registry.example.com:23151 \
  --worker https://worker.example.com:23151 \
  "vorpal" .
```

### Using Vorpal.toml for Configuration

To avoid specifying service URLs every time, create a `Vorpal.toml` file:

**Project-level** (`./Vorpal.toml`):
```toml
registry = "https://registry.example.com:23151"
api_token = "your-service-secret-token"

[config]
language = "rust"
name = "myproject"
```

**User-level** (`~/.config/vorpal/Vorpal.toml`):
```toml
registry = "https://registry.example.com:23151"
api_token = "your-service-secret-token"
```

With configuration files, simply run:

```bash
vorpal artifact make "vorpal" .
```

## Authentication

Vorpal uses bearer token authentication. The service secret is automatically generated during `vorpal system keys generate` and stored at `/var/lib/vorpal/key/service.secret`.

### Setting API Token

**Option 1: Environment Variable**
```bash
export VORPAL_API_TOKEN="your-service-secret"
vorpal artifact make "vorpal" .
```

**Option 2: Configuration File**
```toml
# Vorpal.toml
api_token = "your-service-secret"
```

**Option 3: CLI Argument**
```bash
vorpal artifact make --registry https://example.com:23151 "vorpal" .
```

The CLI will automatically use the service secret if running locally, otherwise it reads from `VORPAL_API_TOKEN`.

## Infrastructure as Code

### Terraform Example

Vorpal includes Terraform configurations for AWS deployment in the `terraform/` directory. The setup provisions:

- Registry server (ARM64 Ubuntu)
- Worker nodes for each target platform:
  - `aarch64-linux` (ARM64 Ubuntu)
  - `x86_64-linux` (x86_64 Ubuntu)
  - `aarch64-darwin` (ARM64 macOS - optional)
  - `x86_64-darwin` (x86_64 macOS - optional)

Deploy infrastructure:

```bash
cd terraform/

# Initialize Terraform
terraform init

# Review plan
terraform plan

# Apply (without macOS instances)
terraform apply

# Apply with macOS instances (expensive!)
terraform apply -var="create_mac_instances=true"
```

After deployment:
1. SSH to each instance
2. Install Vorpal
3. Copy keys from registry to workers
4. Start appropriate services

### Docker/Container Deployment

For containerized deployments, ensure:

1. **Persistent storage** for `/var/lib/vorpal` (keys and artifacts)
2. **Network access** between services
3. **TLS certificates** mounted in containers
4. **Port 23151** exposed

Example Docker Compose setup:

```yaml
version: '3.8'

services:
  registry:
    image: vorpal:latest
    command: vorpal services start --services agent,registry
    volumes:
      - vorpal-keys:/var/lib/vorpal/key
      - vorpal-artifacts:/var/lib/vorpal/output
    ports:
      - "23151:23151"
    environment:
      - AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID}
      - AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY}

  worker-linux-amd64:
    image: vorpal:latest
    command: vorpal services start --services worker
    volumes:
      - vorpal-keys:/var/lib/vorpal/key
      - vorpal-artifacts:/var/lib/vorpal/output
    depends_on:
      - registry

  worker-linux-arm64:
    image: vorpal:latest
    platform: linux/arm64
    command: vorpal services start --services worker
    volumes:
      - vorpal-keys:/var/lib/vorpal/key
      - vorpal-artifacts:/var/lib/vorpal/output
    depends_on:
      - registry

volumes:
  vorpal-keys:
  vorpal-artifacts:
```

## Advanced Configuration

### Multi-System Builds

Build for multiple target systems using remote workers:

```rust
use vorpal_sdk::{
    api::artifact::ArtifactSystem::{Aarch64Darwin, Aarch64Linux, X8664Darwin, X8664Linux},
    artifact::language::rust::RustBuilder,
    context::get_context,
};

#[tokio::main]
async fn main() -> Result<()> {
    let ctx = &mut get_context().await?;
    
    // All four systems built in parallel on appropriate workers
    let systems = vec![Aarch64Darwin, Aarch64Linux, X8664Darwin, X8664Linux];
    
    RustBuilder::new("myapp", systems).build(ctx).await?;
    
    ctx.run().await
}
```

### Custom Worker Endpoints

Specify different workers for specific builds:

```bash
# Use a powerful Linux worker for heavy compilation
vorpal artifact make \
  --worker https://heavy-worker.example.com:23151 \
  "large-project" .
```

### Registry with S3 Backend

For production deployments, use S3 for artifact storage:

```bash
# On registry server
export AWS_ACCESS_KEY_ID="your-key"
export AWS_SECRET_ACCESS_KEY="your-secret"
export AWS_DEFAULT_REGION="us-east-1"

vorpal services start \
  --services agent,registry \
  --registry-backend s3 \
  --registry-backend-s3-bucket vorpal-artifacts-prod
```

Benefits:
- Centralized artifact storage
- Redundancy and durability
- Scale workers independently
- Shared cache across all workers

## Security Considerations

1. **TLS Encryption**: All gRPC communication uses TLS with mutual authentication
2. **Service Secrets**: Protect `/var/lib/vorpal/key/service.secret` - it's your authentication token
3. **Network Security**: Use firewalls to restrict access to port 23151
4. **Key Distribution**: Securely copy keys to worker nodes (use SSH, secrets manager, etc.)
5. **S3 Permissions**: When using S3 backend, ensure proper IAM permissions

Example IAM policy for S3 backend:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "s3:GetObject",
        "s3:PutObject",
        "s3:ListBucket"
      ],
      "Resource": [
        "arn:aws:s3:::vorpal-artifacts/*",
        "arn:aws:s3:::vorpal-artifacts"
      ]
    }
  ]
}
```

## Troubleshooting

### Connection Issues

**Problem**: Client can't connect to remote services

**Solutions**:
```bash
# Check service is running
curl -k https://registry.example.com:23151/health

# Verify TLS certificates
openssl s_client -connect registry.example.com:23151

# Check firewall rules
telnet registry.example.com 23151
```

### Authentication Errors

**Problem**: "failed to load service secret" or authentication failures

**Solutions**:
```bash
# Verify service secret exists
cat /var/lib/vorpal/key/service.secret

# Set API token explicitly
export VORPAL_API_TOKEN=$(cat /var/lib/vorpal/key/service.secret)

# Check certificate permissions
ls -la /var/lib/vorpal/key/
```

### Worker Not Building

**Problem**: Builds fail on remote worker

**Solutions**:
```bash
# Check worker logs
journalctl -u vorpal-worker -f

# Verify worker can reach registry
curl -k https://registry.example.com:23151

# Ensure worker has build dependencies
rustc --version  # for Rust builds
go version       # for Go builds
```

### Build Artifacts Not Found

**Problem**: Artifacts not available after remote build

**Solutions**:
```bash
# Check registry backend
vorpal services start --services registry --registry-backend local

# Verify S3 bucket access (if using S3)
aws s3 ls s3://vorpal-artifacts/

# Check artifact output directory
ls -la /var/lib/vorpal/output/
```

## Monitoring and Debugging

### Service Health Checks

Each service exposes gRPC health endpoints:

```bash
# Install grpcurl
go install github.com/fullstorydev/grpcurl/cmd/grpcurl@latest

# Check agent health
grpcurl -insecure localhost:23151 grpc.health.v1.Health/Check

# Check registry health
grpcurl -insecure registry.example.com:23151 grpc.health.v1.Health/Check
```

### Log Levels

Control logging verbosity:

```bash
# Debug level
vorpal --level debug artifact make "vorpal" .

# Trace level (very verbose)
vorpal --level trace services start
```

### Service Discovery

List available services:

```bash
# Show available gRPC services
grpcurl -insecure localhost:23151 list

# Expected output:
# grpc.health.v1.Health
# vorpal.agent.AgentService
# vorpal.archive.ArchiveService
# vorpal.artifact.ArtifactService
# vorpal.worker.WorkerService
```

## Performance Optimization

### Parallel Builds

Workers execute builds in parallel for different target systems. Ensure:

1. **Sufficient workers** for your target platforms
2. **Adequate worker resources** (CPU, memory, disk)
3. **Network bandwidth** between services

### Artifact Caching

Vorpal caches artifacts by content hash:

- Source archives are cached and reused
- Built artifacts are stored in registry
- Lockfile tracks source digests for reproducibility

To force rebuild:

```bash
vorpal artifact make --rebuild "vorpal" .
```

To unlock and update sources:

```bash
vorpal artifact make --unlock "vorpal" .
```

## Best Practices

1. **Use S3 backend in production** for durability and scalability
2. **Deploy workers per target architecture** (one for each system you build)
3. **Centralize registry service** for artifact sharing
4. **Use configuration files** to avoid repeating service URLs
5. **Secure service secrets** with secrets management tools
6. **Monitor worker health** with health checks
7. **Scale workers horizontally** as build load increases
8. **Use lockfiles** for reproducible builds
9. **Version your infrastructure** with Terraform or similar tools
10. **Test locally first** before deploying remotely

## Example: Production Setup

Complete example for a production remote build infrastructure:

```bash
# 1. Deploy infrastructure
cd terraform/
terraform apply

# 2. Setup registry server (registry.example.com)
ssh ubuntu@registry.example.com
curl -fsSL https://github.com/ALT-F4-LLC/vorpal/blob/main/script/install.sh | sh
vorpal system keys generate
export AWS_ACCESS_KEY_ID="xxx"
export AWS_SECRET_ACCESS_KEY="yyy"
vorpal services start \
  --services agent,registry \
  --registry-backend s3 \
  --registry-backend-s3-bucket vorpal-prod

# 3. Setup workers
for worker in worker-linux-x86 worker-linux-arm worker-macos-x86 worker-macos-arm; do
  ssh $worker "curl -fsSL https://github.com/ALT-F4-LLC/vorpal/blob/main/script/install.sh | sh"
  scp /var/lib/vorpal/key/* $worker:/var/lib/vorpal/key/
  ssh $worker "vorpal services start --services worker"
done

# 4. Configure local client
cat > ~/.config/vorpal/Vorpal.toml <<EOF
registry = "https://registry.example.com:23151"
api_token = "$(cat /var/lib/vorpal/key/service.secret)"
EOF

# 5. Build your project
cd ~/myproject
vorpal artifact make "myapp" .
```

## Summary

Vorpal's remote build system enables:

- **Distributed builds** across multiple architectures
- **Scalable infrastructure** with independent service scaling
- **Reproducible builds** with content-addressed artifacts
- **Flexible deployment** (local, cloud, hybrid)
- **Secure communication** with TLS and authentication

Key commands:
- `vorpal system keys generate` - Setup authentication
- `vorpal services start` - Run services
- `vorpal artifact make --agent <URL> --registry <URL> --worker <URL>` - Remote build

For more information, see:
- Main README: `README.md`
- Repository structure: `AGENTS.md`
- Architecture diagrams: `vorpal-domains.svg`
