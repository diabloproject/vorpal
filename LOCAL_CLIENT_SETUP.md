# Local Client Setup for Kubernetes Cluster

This guide shows you how to configure your local machine to send build jobs to Vorpal services running in your Kubernetes cluster.

## Overview

After deploying Vorpal to Kubernetes, you need to:
1. Get the registry service endpoint from your cluster
2. Get the service authentication token
3. Configure your local Vorpal CLI to use the remote services
4. (Optional) Install local TLS certificates for secure communication

## Step-by-Step Setup

### Step 1: Get the Registry Service Endpoint

First, find out how to access your registry service:

```bash
# Check the service type
kubectl get svc vorpal-registry -n vorpal

# For LoadBalancer (recommended for cloud deployments)
REGISTRY_IP=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
# Or for AWS/ELB which uses hostname
REGISTRY_IP=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
REGISTRY_URL="https://${REGISTRY_IP}:23151"

# For NodePort (on-premises or development)
NODE_PORT=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.spec.ports[0].nodePort}')
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
# If no external IP, use internal IP
[[ -z "$NODE_IP" ]] && NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
REGISTRY_URL="https://${NODE_IP}:${NODE_PORT}"

# For ClusterIP with port-forward (development/testing)
# Run this in a separate terminal and keep it running:
kubectl port-forward -n vorpal svc/vorpal-registry 23151:23151
REGISTRY_URL="https://localhost:23151"

echo "Registry URL: ${REGISTRY_URL}"
```

### Step 2: Get the Service Authentication Token

Extract the service secret from your Kubernetes cluster:

```bash
# Get the service secret from Kubernetes
kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d > /tmp/service.secret

# View it
API_TOKEN=$(cat /tmp/service.secret)
echo "API Token: ${API_TOKEN}"
```

Alternatively, if you still have the original keys from when you ran `vorpal system keys generate`:

```bash
API_TOKEN=$(cat /var/lib/vorpal/key/service.secret)
```

### Step 3: Configure Local Vorpal CLI

You have three options to configure your local client:

#### Option A: User-level Configuration (Recommended)

Create a configuration file in your home directory that applies to all projects:

```bash
# Create config directory
mkdir -p ~/.config/vorpal

# Create configuration file
cat > ~/.config/vorpal/Vorpal.toml <<EOF
# Vorpal User Configuration
# This configuration applies to all builds unless overridden

# Registry service endpoint (from Step 1)
registry = "${REGISTRY_URL}"

# API token for authentication (from Step 2)
api_token = "${API_TOKEN}"
EOF

# Secure the file (contains authentication token)
chmod 600 ~/.config/vorpal/Vorpal.toml

echo "✓ User configuration created at ~/.config/vorpal/Vorpal.toml"
```

#### Option B: Project-level Configuration

Create a `Vorpal.toml` in your project directory (useful for team projects):

```bash
cd /path/to/your/project

cat > Vorpal.toml <<EOF
# Vorpal Project Configuration

# Registry service endpoint
registry = "${REGISTRY_URL}"

# API token (or use environment variable VORPAL_API_TOKEN)
api_token = "${API_TOKEN}"

# Project-specific settings
[config]
language = "rust"  # or "go", "python", etc.
name = "myproject"

# Optional: Source configuration
[config.source]
includes = ["src", "lib"]
EOF

echo "✓ Project configuration created at ./Vorpal.toml"
```

**Note:** For team projects, consider using environment variables for `api_token` instead of committing it to version control.

#### Option C: Environment Variables

Use environment variables (useful for CI/CD or temporary configurations):

```bash
# Add to your shell profile (~/.bashrc, ~/.zshrc, etc.)
export VORPAL_REGISTRY="${REGISTRY_URL}"
export VORPAL_API_TOKEN="${API_TOKEN}"

# Or create a .envrc file (if using direnv)
cat > .envrc <<EOF
export VORPAL_REGISTRY="${REGISTRY_URL}"
export VORPAL_API_TOKEN="${API_TOKEN}"
EOF
direnv allow
```

### Step 4: (Optional) Install TLS Certificates Locally

For secure communication, you may want to install the CA certificate:

```bash
# Extract CA certificate from Kubernetes
kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.ca\.pem}' | base64 -d > /tmp/vorpal-ca.pem

# Option 1: Use system certificate store (macOS)
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/vorpal-ca.pem

# Option 2: Use system certificate store (Linux - Debian/Ubuntu)
sudo cp /tmp/vorpal-ca.pem /usr/local/share/ca-certificates/vorpal-ca.crt
sudo update-ca-certificates

# Option 3: Store for Vorpal only (create local key directory)
mkdir -p ~/.vorpal/key
kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.ca\.pem}' | base64 -d > ~/.vorpal/key/ca.pem
```

**Note:** Most setups work fine without installing certificates locally as the client can use `-k` or `--insecure` flags if needed.

## Verify Configuration

### Test 1: Check Configuration

```bash
# If using user-level config
cat ~/.config/vorpal/Vorpal.toml

# If using project-level config
cat ./Vorpal.toml

# If using environment variables
echo "Registry: $VORPAL_REGISTRY"
echo "Token: $VORPAL_API_TOKEN"
```

### Test 2: Test Connectivity

```bash
# Test if you can reach the registry (using curl)
curl -k -H "Authorization: Bearer ${API_TOKEN}" ${REGISTRY_URL}/health || echo "Note: gRPC endpoint may not respond to HTTP"

# Or use kubectl to check pod logs
kubectl logs -n vorpal -l component=registry --tail=20
```

### Test 3: Build Something!

```bash
# Initialize a test project
mkdir -p ~/vorpal-test && cd ~/vorpal-test
vorpal artifact init

# Build the artifact using the remote cluster
vorpal artifact make "vorpal" .

# If successful, you'll see output like:
# [INFO] Connecting to registry: https://your-registry:23151
# [INFO] Preparing artifact...
# [INFO] Building on remote workers...
# [INFO] Build complete!
```

## Advanced Configuration

### Multiple Environments

You can configure different environments by switching configuration files:

```bash
# Production
cat > ~/.config/vorpal/Vorpal.prod.toml <<EOF
registry = "https://prod-vorpal.example.com:23151"
api_token = "prod-token"
EOF

# Development
cat > ~/.config/vorpal/Vorpal.dev.toml <<EOF
registry = "https://dev-vorpal.example.com:23151"
api_token = "dev-token"
EOF

# Use with --config flag
vorpal artifact make --config ~/.config/vorpal/Vorpal.prod.toml "vorpal" .
```

### Specify Services Individually

You can override specific service endpoints:

```bash
vorpal artifact make \
  --agent https://agent.example.com:23151 \
  --registry https://registry.example.com:23151 \
  --worker https://worker.example.com:23151 \
  "vorpal" .
```

### Per-Project Configuration for Teams

For team projects, use a combination of checked-in config and environment variables:

```bash
# Vorpal.toml (checked into git)
cat > Vorpal.toml <<EOF
# Team-shared configuration
registry = "https://team-vorpal.example.com:23151"

[config]
language = "rust"
name = "team-project"

[config.source]
includes = ["src", "lib"]
EOF

# .env (NOT checked into git, in .gitignore)
cat > .env <<EOF
# Personal authentication
VORPAL_API_TOKEN=your-personal-token
EOF

# .gitignore
echo ".env" >> .gitignore
echo "Vorpal.lock" >> .gitignore
```

### Using with Docker/Podman

If you're running builds locally in containers, mount the config:

```bash
docker run -it --rm \
  -v ~/.config/vorpal:/root/.config/vorpal:ro \
  -v $(pwd):/workspace \
  -w /workspace \
  vorpal:latest \
  artifact make "vorpal" .
```

## Configuration Precedence

Vorpal resolves configuration in this order (highest to lowest priority):

1. **Command-line arguments** (`--registry`, `--agent`, `--worker`, etc.)
2. **Environment variables** (`VORPAL_REGISTRY`, `VORPAL_API_TOKEN`)
3. **Project-level config** (`./Vorpal.toml` in current directory)
4. **User-level config** (`~/.config/vorpal/Vorpal.toml`)
5. **Default values** (localhost:23151)

## Common Use Cases

### Use Case 1: Developer Using Team Cluster

```bash
# One-time setup
mkdir -p ~/.config/vorpal
cat > ~/.config/vorpal/Vorpal.toml <<EOF
registry = "https://team-vorpal.example.com:23151"
api_token = "$(kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d)"
EOF

# Daily usage - just build!
cd ~/my-project
vorpal artifact make "myapp" .
```

### Use Case 2: CI/CD Pipeline

```yaml
# .github/workflows/build.yml
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      
      - name: Configure Vorpal
        run: |
          mkdir -p ~/.config/vorpal
          cat > ~/.config/vorpal/Vorpal.toml <<EOF
          registry = "${{ secrets.VORPAL_REGISTRY }}"
          api_token = "${{ secrets.VORPAL_API_TOKEN }}"
          EOF
      
      - name: Build with Vorpal
        run: vorpal artifact make "myapp" .
```

### Use Case 3: Multiple Projects with Different Settings

```bash
# Project A (uses team cluster)
cd ~/project-a
cat > Vorpal.toml <<EOF
registry = "https://team-vorpal.example.com:23151"
api_token = "${TEAM_TOKEN}"

[config]
language = "rust"
name = "project-a"
EOF

# Project B (uses personal cluster)
cd ~/project-b
cat > Vorpal.toml <<EOF
registry = "https://my-vorpal.example.com:23151"
api_token = "${MY_TOKEN}"

[config]
language = "go"
name = "project-b"
EOF

# Each project uses its own configuration automatically
cd ~/project-a && vorpal artifact make "project-a" .
cd ~/project-b && vorpal artifact make "project-b" .
```

### Use Case 4: Temporary Override for Testing

```bash
# Normally uses cluster from config, but test with local services
VORPAL_REGISTRY="https://localhost:23151" vorpal artifact make "vorpal" .

# Or with CLI flags
vorpal artifact make --registry https://test-cluster:23151 "vorpal" .
```

## Troubleshooting

### Problem: "Connection refused" or "Cannot connect to registry"

```bash
# Check if registry is accessible
curl -k ${REGISTRY_URL} || telnet ${REGISTRY_IP} 23151

# Check if port-forward is running (for ClusterIP)
ps aux | grep "kubectl port-forward"

# Check registry pod status
kubectl get pods -n vorpal -l component=registry

# Check registry logs
kubectl logs -n vorpal -l component=registry --tail=50
```

### Problem: "Authentication failed" or "Invalid token"

```bash
# Verify token matches what's in Kubernetes
CLUSTER_TOKEN=$(kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d)
LOCAL_TOKEN=$(cat ~/.config/vorpal/Vorpal.toml | grep api_token | cut -d'"' -f2)

echo "Cluster token: ${CLUSTER_TOKEN}"
echo "Local token:   ${LOCAL_TOKEN}"

# Update if they don't match
sed -i "s/api_token = .*/api_token = \"${CLUSTER_TOKEN}\"/" ~/.config/vorpal/Vorpal.toml
```

### Problem: "TLS certificate verification failed"

```bash
# Option 1: Use insecure mode (development only)
vorpal artifact make --insecure "vorpal" .

# Option 2: Install CA certificate (see Step 4 above)

# Option 3: Use HTTP instead of HTTPS (NOT recommended for production)
# Update registry URL to use http:// instead of https://
```

### Problem: "Workers not found" or "No workers available"

```bash
# Check if workers are running
kubectl get pods -n vorpal -l component=worker

# Check worker logs
kubectl logs -n vorpal -l component=worker --tail=50

# Scale up workers if needed
kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=2
kubectl scale deployment vorpal-worker-x86-64-linux -n vorpal --replicas=2
```

### Problem: "Configuration not found"

```bash
# Check if config file exists
ls -la ~/.config/vorpal/Vorpal.toml
ls -la ./Vorpal.toml

# Check if environment variables are set
env | grep VORPAL

# Enable debug logging to see what config is being used
vorpal --level debug artifact make "vorpal" .
```

## Quick Setup Script

Here's a complete script to automate the local setup:

```bash
#!/usr/bin/env bash
# setup-local-vorpal.sh

set -euo pipefail

echo "Setting up local Vorpal client for Kubernetes cluster..."

# Get registry endpoint
echo "Getting registry endpoint..."
REGISTRY_IP=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$REGISTRY_IP" ]]; then
    REGISTRY_IP=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
fi
if [[ -z "$REGISTRY_IP" ]]; then
    NODE_PORT=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.spec.ports[0].nodePort}')
    REGISTRY_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
    REGISTRY_URL="https://${REGISTRY_IP}:${NODE_PORT}"
else
    REGISTRY_URL="https://${REGISTRY_IP}:23151"
fi

echo "Registry URL: ${REGISTRY_URL}"

# Get API token
echo "Getting API token..."
API_TOKEN=$(kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d)

# Create config
echo "Creating user configuration..."
mkdir -p ~/.config/vorpal

cat > ~/.config/vorpal/Vorpal.toml <<EOF
# Vorpal User Configuration
# Generated on $(date)

registry = "${REGISTRY_URL}"
api_token = "${API_TOKEN}"
EOF

chmod 600 ~/.config/vorpal/Vorpal.toml

echo "✓ Configuration created at ~/.config/vorpal/Vorpal.toml"
echo ""
echo "You can now build with: vorpal artifact make \"vorpal\" ."
echo ""
echo "To test connectivity:"
echo "  kubectl logs -n vorpal -l component=registry --tail=20"
```

Save this as `setup-local-vorpal.sh`, make it executable, and run it:

```bash
chmod +x setup-local-vorpal.sh
./setup-local-vorpal.sh
```

## Summary

Your local setup is complete when:

- ✅ You can get the registry endpoint from Kubernetes
- ✅ You have the service authentication token
- ✅ Configuration file exists at `~/.config/vorpal/Vorpal.toml` or `./Vorpal.toml`
- ✅ You can successfully run `vorpal artifact make "vorpal" .`

Now you're ready to build artifacts using your Kubernetes cluster! 🚀

## See Also

- [K8S_DEPLOYMENT.md](K8S_DEPLOYMENT.md) - Kubernetes deployment guide
- [K8S_QUICKSTART.md](K8S_QUICKSTART.md) - Quick reference
- [REMOTE_BUILD_GUIDE.md](REMOTE_BUILD_GUIDE.md) - Remote build system documentation
