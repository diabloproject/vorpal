# Vorpal Kubernetes Quick Reference

## Files Created

- **`k8s-deployment.yaml`** - Complete Kubernetes manifest with all resources
- **`K8S_DEPLOYMENT.md`** - Comprehensive deployment documentation
- **`Dockerfile`** - Multi-stage Docker build for Vorpal
- **`.dockerignore`** - Docker build optimization
- **`script/deploy-k8s.sh`** - Automated deployment script

## Quick Start

### 1. Build and Push Docker Image

```bash
# Build the image
docker build -t your-registry/vorpal:v1.0.0 .

# Push to registry
docker push your-registry/vorpal:v1.0.0
```

### 2. Deploy to Kubernetes

```bash
# Automated deployment
VORPAL_IMAGE=your-registry/vorpal:v1.0.0 ./script/deploy-k8s.sh

# Or manual deployment
vorpal system keys generate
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
```

### 3. Get Registry Endpoint

```bash
# Get service endpoint
kubectl get svc vorpal-registry -n vorpal

# Configure local client
cat > ~/.config/vorpal/Vorpal.toml <<EOF
registry = "https://<REGISTRY_IP>:23151"
api_token = "$(cat /var/lib/vorpal/key/service.secret)"
EOF
```

### 4. Build with Vorpal

```bash
vorpal artifact make "vorpal" .
```

## Common Commands

```bash
# Check deployment status
kubectl get all -n vorpal

# View logs
kubectl logs -n vorpal -l component=registry -f
kubectl logs -n vorpal -l component=worker -f

# Scale workers
kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=5

# Delete deployment
kubectl delete -f k8s-deployment.yaml

# Delete everything
kubectl delete namespace vorpal
```

## Architecture in Kubernetes

```
┌─────────────────────────────────────────────┐
│           Kubernetes Cluster                 │
│                                              │
│  ┌────────────────────────────────────┐    │
│  │  Namespace: vorpal                  │    │
│  │                                      │    │
│  │  ┌──────────────────────────────┐  │    │
│  │  │ Service: vorpal-registry     │  │    │
│  │  │ (LoadBalancer/NodePort)      │  │    │
│  │  │ Port: 23151                  │  │    │
│  │  └────────────┬─────────────────┘  │    │
│  │               │                     │    │
│  │               ▼                     │    │
│  │  ┌──────────────────────────────┐  │    │
│  │  │ Deployment: vorpal-registry  │  │    │
│  │  │ - Agent service              │  │    │
│  │  │ - Registry service           │  │    │
│  │  │ PVC: artifacts, registry     │  │    │
│  │  └──────────────────────────────┘  │    │
│  │                                      │    │
│  │  ┌──────────────────────────────┐  │    │
│  │  │ Deployment: worker-aarch64   │  │    │
│  │  │ - Linux ARM64 builds         │  │    │
│  │  │ - HPA: 1-10 replicas         │  │    │
│  │  │ NodeSelector: arm64          │  │    │
│  │  └──────────────────────────────┘  │    │
│  │                                      │    │
│  │  ┌──────────────────────────────┐  │    │
│  │  │ Deployment: worker-x86-64    │  │    │
│  │  │ - Linux x86_64 builds        │  │    │
│  │  │ - HPA: 1-10 replicas         │  │    │
│  │  │ NodeSelector: amd64          │  │    │
│  │  └──────────────────────────────┘  │    │
│  │                                      │    │
│  │  ┌──────────────────────────────┐  │    │
│  │  │ Secret: vorpal-tls           │  │    │
│  │  │ - TLS certificates           │  │    │
│  │  │ - Service auth token         │  │    │
│  │  └──────────────────────────────┘  │    │
│  └────────────────────────────────────┘    │
└─────────────────────────────────────────────┘
```

## Resource Requirements

### Registry
- **CPU**: 1-2 cores
- **Memory**: 2-4 GB
- **Storage**: 50 GB (+ shared artifacts)

### Workers
- **CPU**: 2-4 cores per worker
- **Memory**: 4-8 GB per worker
- **Storage**: Ephemeral + shared artifacts

### Cluster Requirements
- Multi-architecture nodes (arm64 + amd64) OR single architecture
- Storage class with ReadWriteMany support (NFS, EFS, etc.)
- Metrics server (for HPA)
- LoadBalancer or Ingress controller (for external access)

## Customization Points

1. **Storage**: Update `storageClassName` in PVCs
2. **Image**: Change `image:` in deployments
3. **Replicas**: Adjust worker replica counts
4. **Resources**: Modify CPU/memory requests/limits
5. **Service Type**: LoadBalancer, NodePort, or ClusterIP
6. **S3 Backend**: Uncomment AWS env vars in registry
7. **Node Selectors**: Add custom node labels
8. **Network Policies**: Restrict traffic (see K8S_DEPLOYMENT.md)

## Troubleshooting

```bash
# Pods not starting
kubectl describe pod -n vorpal <pod-name>
kubectl get events -n vorpal --sort-by='.lastTimestamp'

# Storage issues
kubectl describe pvc -n vorpal vorpal-artifacts

# Network issues
kubectl exec -n vorpal <worker-pod> -- curl -k https://vorpal-registry.vorpal.svc.cluster.local:23151

# View detailed logs
kubectl logs -n vorpal <pod-name> --previous
kubectl logs -n vorpal <pod-name> --all-containers=true
```

## Production Checklist

- [ ] Build and push Docker image to registry
- [ ] Generate TLS certificates
- [ ] Create Kubernetes secrets
- [ ] Update storage class
- [ ] Configure S3 backend (recommended)
- [ ] Set resource limits
- [ ] Enable monitoring (Prometheus)
- [ ] Configure network policies
- [ ] Set up Ingress with TLS
- [ ] Enable HPA
- [ ] Configure backup strategy
- [ ] Test multi-architecture builds
- [ ] Document recovery procedures

## See Also

- [K8S_DEPLOYMENT.md](K8S_DEPLOYMENT.md) - Full deployment guide
- [REMOTE_BUILD_GUIDE.md](REMOTE_BUILD_GUIDE.md) - Remote build documentation
- [README.md](README.md) - Main Vorpal documentation
