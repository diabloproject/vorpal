# Kubernetes Deployment Guide for Vorpal

This guide explains how to deploy Vorpal's distributed build system to a Kubernetes cluster.

## Architecture

The Kubernetes deployment includes:

- **Registry Service**: Runs agent and registry services (LoadBalancer/NodePort for external access)
- **Worker Deployments**: Separate deployments for different architectures (ARM64 and x86_64 Linux)
- **Persistent Storage**: PVCs for artifacts and registry data
- **TLS Secrets**: Certificates for secure gRPC communication
- **Auto-scaling**: HPA for worker pods based on CPU/memory usage

## Prerequisites

1. **Kubernetes cluster** with:
   - Multi-architecture node support (amd64 and arm64 nodes) OR single architecture
   - StorageClass with `ReadWriteMany` support (for shared artifacts) - e.g., NFS, EFS, or cloud provider storage
   - Metrics server installed (for HPA)

2. **kubectl** configured to access your cluster

3. **Vorpal binary** built and containerized:
   ```bash
   # Build Vorpal
   make build
   
   # Create Docker image (see Dockerfile example below)
   docker build -t your-registry/vorpal:latest .
   docker push your-registry/vorpal:latest
   ```

4. **TLS certificates** generated:
   ```bash
   # Generate keys locally
   vorpal system keys generate
   ```

## Quick Start

### 1. Prepare TLS Secrets

First, generate the Vorpal keys and create Kubernetes secrets:

```bash
# Generate keys (if not already done)
vorpal system keys generate

# Base64 encode the certificate files
CA_PEM=$(cat /var/lib/vorpal/key/ca.pem | base64)
SERVICE_PEM=$(cat /var/lib/vorpal/key/service.pem | base64)
SERVICE_KEY=$(cat /var/lib/vorpal/key/service.key | base64)
SERVICE_SECRET=$(cat /var/lib/vorpal/key/service.secret | base64)

# Update the k8s-deployment.yaml secret section with the encoded values
# Or create the secret directly:
kubectl create namespace vorpal

kubectl create secret generic vorpal-tls \
  --namespace=vorpal \
  --from-file=ca.pem=/var/lib/vorpal/key/ca.pem \
  --from-file=service.pem=/var/lib/vorpal/key/service.pem \
  --from-file=service.key=/var/lib/vorpal/key/service.key \
  --from-file=service.secret=/var/lib/vorpal/key/service.secret
```

### 2. Update Configuration

Edit `k8s-deployment.yaml`:

1. **Update Docker image**: Replace `vorpal:latest` with your actual image (e.g., `gcr.io/myproject/vorpal:v1.0.0`)
2. **Configure storage**: Update `storageClassName` to match your cluster's storage class
3. **Adjust resources**: Modify CPU/memory requests and limits based on your workload
4. **Service type**: Change registry service type if needed (LoadBalancer, NodePort, or ClusterIP)

### 3. Deploy to Kubernetes

```bash
# Apply all resources
kubectl apply -f k8s-deployment.yaml

# Check deployment status
kubectl get pods -n vorpal -w

# Check services
kubectl get svc -n vorpal
```

### 4. Access the Registry

Get the registry service endpoint:

```bash
# For LoadBalancer
REGISTRY_URL=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "Registry: https://${REGISTRY_URL}:23151"

# For NodePort
NODE_PORT=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.spec.ports[0].nodePort}')
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
echo "Registry: https://${NODE_IP}:${NODE_PORT}"
```

### 5. Configure Client

On your local machine, configure Vorpal to use the remote registry:

```bash
# Create or edit ~/.config/vorpal/Vorpal.toml
cat > ~/.config/vorpal/Vorpal.toml <<EOF
registry = "https://${REGISTRY_URL}:23151"
api_token = "$(cat /var/lib/vorpal/key/service.secret)"
EOF
```

Or use environment variables:

```bash
export VORPAL_REGISTRY="https://${REGISTRY_URL}:23151"
export VORPAL_API_TOKEN="$(cat /var/lib/vorpal/key/service.secret)"
```

### 6. Build an Artifact

```bash
# Build using the Kubernetes cluster
vorpal artifact make "vorpal" .
```

## Docker Image

Create a `Dockerfile` for Vorpal:

```dockerfile
# Multi-stage build for Vorpal
FROM rust:1.89.0 as builder

WORKDIR /build

# Copy source
COPY . .

# Build release binary
RUN cargo build --release

# Runtime image
FROM ubuntu:24.04

# Install runtime dependencies
RUN apt-get update && apt-get install -y \
    ca-certificates \
    bubblewrap \
    git \
    curl \
    && rm -rf /var/lib/apt/lists/*

# Copy binary from builder
COPY --from=builder /build/target/release/vorpal /usr/local/bin/vorpal

# Create directories
RUN mkdir -p /var/lib/vorpal/key /var/lib/vorpal/output

# Set entrypoint
ENTRYPOINT ["/usr/local/bin/vorpal"]
CMD ["services", "start"]
```

Build and push:

```bash
docker build -t your-registry/vorpal:latest .
docker push your-registry/vorpal:latest
```

## Advanced Configuration

### S3 Backend for Registry

To use S3 for artifact storage:

1. Create AWS credentials secret:

```bash
kubectl create secret generic aws-credentials \
  --namespace=vorpal \
  --from-literal=access-key-id=YOUR_ACCESS_KEY \
  --from-literal=secret-access-key=YOUR_SECRET_KEY
```

2. Uncomment the AWS environment variables in the registry deployment
3. Update the registry args to include S3 backend:

```yaml
args:
  - services
  - start
  - --services
  - agent,registry
  - --port
  - "23151"
  - --registry-backend
  - s3
  - --registry-backend-s3-bucket
  - your-vorpal-bucket
```

### Custom Worker Configurations

Add workers for specific build requirements:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: vorpal-worker-heavy
  namespace: vorpal
spec:
  replicas: 1
  template:
    spec:
      nodeSelector:
        workload-type: heavy-builds
      containers:
      - name: worker
        resources:
          requests:
            memory: "16Gi"
            cpu: "8000m"
          limits:
            memory: "32Gi"
            cpu: "16000m"
```

### Ingress for External Access

Add an Ingress resource for HTTPS access:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: vorpal-registry-ingress
  namespace: vorpal
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-prod
    nginx.ingress.kubernetes.io/backend-protocol: "GRPC"
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - vorpal.example.com
    secretName: vorpal-tls-ingress
  rules:
  - host: vorpal.example.com
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: vorpal-registry
            port:
              number: 23151
```

### NetworkPolicy for Security

Add network policies to restrict traffic:

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: vorpal-network-policy
  namespace: vorpal
spec:
  podSelector:
    matchLabels:
      app: vorpal
  policyTypes:
  - Ingress
  - Egress
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          name: vorpal
    ports:
    - protocol: TCP
      port: 23151
  egress:
  - to:
    - namespaceSelector:
        matchLabels:
          name: vorpal
    ports:
    - protocol: TCP
      port: 23151
  - to:
    - namespaceSelector: {}
    ports:
    - protocol: TCP
      port: 53  # DNS
    - protocol: UDP
      port: 53
```

## Monitoring

### Health Checks

Check service health:

```bash
# Check pod status
kubectl get pods -n vorpal

# View logs
kubectl logs -n vorpal -l component=registry
kubectl logs -n vorpal -l component=worker

# Describe pod for issues
kubectl describe pod -n vorpal <pod-name>
```

### Metrics

Install Prometheus ServiceMonitor (if using Prometheus Operator):

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: vorpal-monitor
  namespace: vorpal
spec:
  selector:
    matchLabels:
      app: vorpal
  endpoints:
  - port: grpc
    interval: 30s
```

## Troubleshooting

### Pods Not Starting

```bash
# Check events
kubectl get events -n vorpal --sort-by='.lastTimestamp'

# Check pod logs
kubectl logs -n vorpal <pod-name>

# Check resource constraints
kubectl describe pod -n vorpal <pod-name>
```

### Storage Issues

```bash
# Check PVC status
kubectl get pvc -n vorpal

# Check PV
kubectl get pv

# Describe PVC for binding issues
kubectl describe pvc -n vorpal vorpal-artifacts
```

### Network Connectivity

```bash
# Test connectivity from a worker to registry
kubectl exec -n vorpal <worker-pod> -- curl -k https://vorpal-registry.vorpal.svc.cluster.local:23151

# Check service DNS
kubectl exec -n vorpal <worker-pod> -- nslookup vorpal-registry.vorpal.svc.cluster.local
```

### TLS/Authentication Issues

```bash
# Verify secret exists
kubectl get secret vorpal-tls -n vorpal

# Check secret contents (decode base64)
kubectl get secret vorpal-tls -n vorpal -o jsonpath='{.data.service\.secret}' | base64 -d
```

## Scaling

### Manual Scaling

```bash
# Scale workers
kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=5
kubectl scale deployment vorpal-worker-x86-64-linux -n vorpal --replicas=5
```

### Auto-scaling

The deployment includes HPA (HorizontalPodAutoscaler) that automatically scales based on:
- CPU utilization (70% target)
- Memory utilization (80% target)

Adjust HPA settings:

```bash
# Edit HPA
kubectl edit hpa vorpal-worker-aarch64-linux-hpa -n vorpal
```

## Cleanup

Remove all Vorpal resources:

```bash
kubectl delete -f k8s-deployment.yaml

# Or delete namespace (removes everything)
kubectl delete namespace vorpal
```

## Production Recommendations

1. **Use S3 or cloud storage** for artifact persistence
2. **Enable network policies** to restrict traffic
3. **Set up monitoring** with Prometheus and Grafana
4. **Use cert-manager** for automatic TLS certificate renewal
5. **Configure resource quotas** to prevent resource exhaustion
6. **Use pod disruption budgets** for high availability
7. **Enable audit logging** for security compliance
8. **Regular backups** of PVC data
9. **Use dedicated node pools** for different architectures
10. **Implement CI/CD** for automated deployments

## Example: Complete Production Setup

```bash
# 1. Create namespace with labels
kubectl create namespace vorpal
kubectl label namespace vorpal name=vorpal

# 2. Create TLS secrets
kubectl create secret generic vorpal-tls \
  --namespace=vorpal \
  --from-file=ca.pem=/var/lib/vorpal/key/ca.pem \
  --from-file=service.pem=/var/lib/vorpal/key/service.pem \
  --from-file=service.key=/var/lib/vorpal/key/service.key \
  --from-file=service.secret=/var/lib/vorpal/key/service.secret

# 3. Create AWS credentials (if using S3)
kubectl create secret generic aws-credentials \
  --namespace=vorpal \
  --from-literal=access-key-id=$AWS_ACCESS_KEY_ID \
  --from-literal=secret-access-key=$AWS_SECRET_ACCESS_KEY

# 4. Update image in k8s-deployment.yaml
sed -i 's|vorpal:latest|gcr.io/myproject/vorpal:v1.0.0|g' k8s-deployment.yaml

# 5. Deploy
kubectl apply -f k8s-deployment.yaml

# 6. Wait for rollout
kubectl rollout status deployment/vorpal-registry -n vorpal
kubectl rollout status deployment/vorpal-worker-aarch64-linux -n vorpal
kubectl rollout status deployment/vorpal-worker-x86-64-linux -n vorpal

# 7. Get registry endpoint
REGISTRY_IP=$(kubectl get svc vorpal-registry -n vorpal -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "Registry available at: https://${REGISTRY_IP}:23151"

# 8. Test build
vorpal artifact make \
  --registry "https://${REGISTRY_IP}:23151" \
  "vorpal" .
```

## See Also

- [REMOTE_BUILD_GUIDE.md](REMOTE_BUILD_GUIDE.md) - General remote build documentation
- [README.md](README.md) - Main Vorpal documentation
- [CLAUDE.md](CLAUDE.md) - Development commands and architecture
