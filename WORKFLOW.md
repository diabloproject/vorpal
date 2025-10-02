# Complete Workflow: Deploy to K8s and Build Locally

This guide shows the complete end-to-end workflow from deploying Vorpal to Kubernetes to building artifacts from your local machine.

## Visual Overview

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         DEPLOYMENT PHASE                                 │
└─────────────────────────────────────────────────────────────────────────┘

   Local Machine                          Kubernetes Cluster
   ┌──────────────┐                      ┌─────────────────────────┐
   │              │                      │                         │
   │ 1. Generate  │                      │                         │
   │    TLS Keys  │                      │                         │
   │              │                      │                         │
   └──────┬───────┘                      │                         │
          │                              │                         │
          ▼                              │                         │
   ┌──────────────┐                      │                         │
   │              │                      │                         │
   │ 2. Build     │                      │                         │
   │    Docker    │                      │                         │
   │    Image     │                      │                         │
   │              │                      │                         │
   └──────┬───────┘                      │                         │
          │                              │                         │
          ▼                              │                         │
   ┌──────────────┐                      │                         │
   │              │    3. Deploy         │                         │
   │  kubectl     │─────────────────────>│  vorpal-registry        │
   │   apply      │                      │  vorpal-worker-arm64    │
   │              │                      │  vorpal-worker-x86      │
   └──────────────┘                      │                         │
                                         └─────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│                        CONFIGURATION PHASE                               │
└─────────────────────────────────────────────────────────────────────────┘

   Local Machine                          Kubernetes Cluster
   ┌──────────────┐                      ┌─────────────────────────┐
   │              │  4. Get Endpoint     │                         │
   │ Setup Script │◄─────────────────────│  LoadBalancer/NodePort  │
   │              │                      │                         │
   │              │  5. Get Token        │                         │
   │              │◄─────────────────────│  Secret: vorpal-tls     │
   │              │                      │                         │
   └──────┬───────┘                      └─────────────────────────┘
          │
          ▼
   ┌──────────────────────────────┐
   │  ~/.config/vorpal/Vorpal.toml│
   │                               │
   │  registry = "https://..."    │
   │  api_token = "..."           │
   └──────────────────────────────┘

┌─────────────────────────────────────────────────────────────────────────┐
│                          BUILD PHASE                                     │
└─────────────────────────────────────────────────────────────────────────┘

   Local Machine                          Kubernetes Cluster
   ┌──────────────┐                      ┌─────────────────────────┐
   │              │                      │                         │
   │ 6. Run       │  gRPC (TLS)         │  ┌──────────────────┐   │
   │    vorpal    │─────────────────────>│  │  Registry        │   │
   │    artifact  │                      │  │  - Agent         │   │
   │    make      │                      │  │  - Archive       │   │
   │              │                      │  └────────┬─────────┘   │
   └──────────────┘                      │           │             │
          ▲                              │           ▼             │
          │                              │  ┌──────────────────┐   │
          │                              │  │  Worker Pool     │   │
          │    7. Artifacts              │  │  - ARM64 (x2)    │   │
          └──────────────────────────────│  │  - x86_64 (x2)   │   │
                                         │  └──────────────────┘   │
                                         └─────────────────────────┘
```

## Step-by-Step Instructions

### Phase 1: Deployment (One-Time Setup)

#### Step 1: Generate TLS Keys

```bash
# On your local machine
vorpal system keys generate

# This creates keys in /var/lib/vorpal/key/:
# - ca.pem (CA certificate)
# - service.pem (service certificate)
# - service.key (service private key)
# - service.secret (authentication token)
```

#### Step 2: Build and Push Docker Image

```bash
# Build the Vorpal Docker image
cd /path/to/vorpal
docker build -t your-registry/vorpal:v1.0.0 .

# Push to your container registry
docker push your-registry/vorpal:v1.0.0
```

#### Step 3: Deploy to Kubernetes

```bash
# Automated deployment (recommended)
VORPAL_IMAGE=your-registry/vorpal:v1.0.0 ./script/deploy-k8s.sh

# Or manual deployment
kubectl create namespace vorpal
kubectl create secret generic vorpal-tls \
  --namespace=vorpal \
  --from-file=ca.pem=/var/lib/vorpal/key/ca.pem \
  --from-file=service.pem=/var/lib/vorpal/key/service.pem \
  --from-file=service.key=/var/lib/vorpal/key/service.key \
  --from-file=service.secret=/var/lib/vorpal/key/service.secret

# Update image in manifest
sed -i 's|vorpal:latest|your-registry/vorpal:v1.0.0|g' k8s-deployment.yaml

# Deploy
kubectl apply -f k8s-deployment.yaml

# Wait for rollout
kubectl rollout status deployment/vorpal-registry -n vorpal
```

#### Step 4: Verify Deployment

```bash
# Check all pods are running
kubectl get pods -n vorpal

# Expected output:
# NAME                                        READY   STATUS    RESTARTS   AGE
# vorpal-registry-xxxxx                       1/1     Running   0          2m
# vorpal-worker-aarch64-linux-xxxxx           1/1     Running   0          2m
# vorpal-worker-aarch64-linux-yyyyy           1/1     Running   0          2m
# vorpal-worker-x86-64-linux-xxxxx            1/1     Running   0          2m
# vorpal-worker-x86-64-linux-yyyyy            1/1     Running   0          2m

# Check services
kubectl get svc -n vorpal

# Check logs
kubectl logs -n vorpal -l component=registry --tail=20
```

---

### Phase 2: Local Configuration (One-Time Setup)

#### Step 5: Setup Local Client (Automated)

```bash
# Run the setup script
./script/setup-local-client.sh

# This will:
# 1. Get the registry endpoint from Kubernetes
# 2. Extract the authentication token
# 3. Create ~/.config/vorpal/Vorpal.toml
# 4. Extract the CA certificate

# Output:
# ✓ Configuration created: ~/.config/vorpal/Vorpal.toml
# Registry: https://your-ip:23151
```

#### Step 6: Verify Local Configuration

```bash
# Check the configuration file
cat ~/.config/vorpal/Vorpal.toml

# Should contain:
# registry = "https://your-registry-ip:23151"
# api_token = "your-token-here"

# Test connectivity (optional)
kubectl logs -n vorpal -l component=registry --tail=10
```

---

### Phase 3: Building Artifacts (Daily Usage)

#### Step 7: Build Your Project

```bash
# Option A: Build existing project
cd /path/to/your/project
vorpal artifact make "myapp" .

# Option B: Create and build test project
mkdir -p ~/vorpal-test && cd ~/vorpal-test
vorpal artifact init
vorpal artifact make "vorpal" .

# Option C: Build with custom settings
vorpal artifact make \
  --systems aarch64-linux,x86_64-linux \
  --output /tmp/builds \
  "myapp" .
```

#### Step 8: Monitor Build Progress

```bash
# Watch pod activity in real-time
kubectl get pods -n vorpal -w

# View registry logs (build coordination)
kubectl logs -n vorpal -l component=registry -f

# View worker logs (actual build execution)
kubectl logs -n vorpal -l component=worker -f

# View specific worker
kubectl logs -n vorpal vorpal-worker-aarch64-linux-xxxxx -f
```

#### Step 9: Get Build Artifacts

```bash
# Get artifact path
ARTIFACT_PATH=$(vorpal artifact make --path "myapp" .)

# List built artifacts
ls -la "$ARTIFACT_PATH/bin/"

# Run the built binary
$ARTIFACT_PATH/bin/myapp
```

---

## Complete Example: End-to-End

Here's a complete example from scratch:

```bash
# ============================================================================
# PHASE 1: DEPLOY TO KUBERNETES (One-Time)
# ============================================================================

# Step 1: Clone repo and generate keys
cd ~/
git clone https://github.com/ALT-F4-LLC/vorpal.git
cd vorpal
vorpal system keys generate

# Step 2: Build Docker image
docker build -t gcr.io/myproject/vorpal:v1.0.0 .
docker push gcr.io/myproject/vorpal:v1.0.0

# Step 3: Deploy to Kubernetes
VORPAL_IMAGE=gcr.io/myproject/vorpal:v1.0.0 ./script/deploy-k8s.sh

# Wait for deployment (2-5 minutes)
kubectl wait --for=condition=ready pod -l app=vorpal -n vorpal --timeout=5m

# ============================================================================
# PHASE 2: CONFIGURE LOCAL CLIENT (One-Time)
# ============================================================================

# Step 4: Setup local client
./script/setup-local-client.sh

# Verify configuration
cat ~/.config/vorpal/Vorpal.toml

# ============================================================================
# PHASE 3: BUILD ARTIFACTS (Daily Usage)
# ============================================================================

# Step 5: Create test project
mkdir -p ~/my-rust-app && cd ~/my-rust-app
vorpal artifact init

# Step 6: Build the artifact
vorpal artifact make "myapp" .

# Step 7: Run the result
ARTIFACT_PATH=$(vorpal artifact make --path "myapp" .)
$ARTIFACT_PATH/bin/example

# Success! 🎉
```

---

## Configuration Options Summary

### Where to Configure

| Location | Scope | Use Case |
|----------|-------|----------|
| `~/.config/vorpal/Vorpal.toml` | All projects for user | Personal/default settings |
| `./Vorpal.toml` | Current project only | Project-specific settings |
| Environment variables | Current shell session | Temporary overrides |
| CLI flags | Current command only | One-time overrides |

### What to Configure

```toml
# ~/.config/vorpal/Vorpal.toml

# Required: Registry endpoint (from Kubernetes)
registry = "https://your-registry-ip:23151"

# Required: Authentication token
api_token = "your-service-secret"

# Optional: Project settings (usually in project-level config)
[config]
language = "rust"
name = "myproject"

[config.source]
includes = ["src", "lib"]

# Optional: Rust-specific settings
[config.source.rust]
packages = ["mypackage"]
```

---

## Troubleshooting Common Issues

### Issue 1: "Cannot connect to registry"

```bash
# Check registry pod
kubectl get pods -n vorpal -l component=registry

# Check service endpoint
kubectl get svc vorpal-registry -n vorpal

# If using ClusterIP, start port-forward
kubectl port-forward -n vorpal svc/vorpal-registry 23151:23151

# Update config to use localhost
sed -i 's|registry = ".*"|registry = "https://localhost:23151"|' ~/.config/vorpal/Vorpal.toml
```

### Issue 2: "Authentication failed"

```bash
# Get fresh token from cluster
NEW_TOKEN=$(kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d)

# Update config
sed -i "s|api_token = \".*\"|api_token = \"${NEW_TOKEN}\"|" ~/.config/vorpal/Vorpal.toml

# Or re-run setup
./script/setup-local-client.sh
```

### Issue 3: "No workers available"

```bash
# Check worker pods
kubectl get pods -n vorpal -l component=worker

# Scale up if needed
kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=3
kubectl scale deployment vorpal-worker-x86-64-linux -n vorpal --replicas=3

# Wait for workers to be ready
kubectl wait --for=condition=ready pod -l component=worker -n vorpal
```

### Issue 4: "Build failed on worker"

```bash
# View worker logs
kubectl logs -n vorpal -l component=worker --tail=100

# View specific failing worker
kubectl get pods -n vorpal -l component=worker
kubectl logs -n vorpal <worker-pod-name>

# Check if workers have required build tools
kubectl exec -n vorpal <worker-pod-name> -- which rustc
kubectl exec -n vorpal <worker-pod-name> -- which go
```

---

## Quick Reference Commands

```bash
# Deployment
./script/deploy-k8s.sh                    # Deploy to Kubernetes
./script/deploy-k8s.sh status             # Check deployment status
./script/deploy-k8s.sh endpoint           # Show registry endpoint
./script/deploy-k8s.sh delete             # Delete deployment

# Local Setup
./script/setup-local-client.sh            # Configure local client
cat ~/.config/vorpal/Vorpal.toml          # View config

# Building
vorpal artifact make "myapp" .            # Build artifact
vorpal artifact make --path "myapp" .     # Get artifact path
vorpal artifact make --rebuild "myapp" .  # Force rebuild

# Monitoring
kubectl get all -n vorpal                 # View all resources
kubectl logs -n vorpal -l component=registry -f  # Registry logs
kubectl logs -n vorpal -l component=worker -f    # Worker logs

# Scaling
kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=5
kubectl scale deployment vorpal-worker-x86-64-linux -n vorpal --replicas=5

# Troubleshooting
kubectl describe pod -n vorpal <pod-name>
kubectl get events -n vorpal --sort-by='.lastTimestamp'
kubectl port-forward -n vorpal svc/vorpal-registry 23151:23151
```

---

## Next Steps

After completing this workflow:

1. ✅ Vorpal is running in your Kubernetes cluster
2. ✅ Your local machine is configured to use it
3. ✅ You can build artifacts remotely

Now you can:

- **Scale workers** for faster builds
- **Enable S3 backend** for production artifact storage
- **Add monitoring** with Prometheus and Grafana
- **Setup CI/CD** to use your Vorpal cluster
- **Configure multiple environments** (dev/staging/prod)

For more information:
- [LOCAL_CLIENT_SETUP.md](LOCAL_CLIENT_SETUP.md) - Detailed client configuration
- [K8S_DEPLOYMENT.md](K8S_DEPLOYMENT.md) - Advanced Kubernetes configurations
- [REMOTE_BUILD_GUIDE.md](REMOTE_BUILD_GUIDE.md) - Remote build system details
