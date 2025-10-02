#!/usr/bin/env bash
# Setup local Vorpal client to use Kubernetes cluster
# This script configures your local machine to send builds to a remote Vorpal cluster

set -euo pipefail

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Configuration
NAMESPACE="${VORPAL_K8S_NAMESPACE:-vorpal}"
CONFIG_DIR="${HOME}/.config/vorpal"
CONFIG_FILE="${CONFIG_DIR}/Vorpal.toml"

echo "╔════════════════════════════════════════════════════════════╗"
echo "║     Setup Local Vorpal Client for Kubernetes Cluster      ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""

# Check prerequisites
log_info "Checking prerequisites..."

if ! command -v kubectl &> /dev/null; then
    log_error "kubectl not found. Please install kubectl."
    exit 1
fi

if ! kubectl cluster-info &> /dev/null; then
    log_error "Cannot connect to Kubernetes cluster. Check your kubeconfig."
    exit 1
fi

if ! kubectl get namespace "$NAMESPACE" &> /dev/null; then
    log_error "Namespace '$NAMESPACE' not found. Deploy Vorpal first with: ./script/deploy-k8s.sh"
    exit 1
fi

log_info "Prerequisites check passed ✓"
echo ""

# Get registry endpoint
log_info "Getting registry service endpoint..."

SERVICE_TYPE=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.spec.type}' 2>/dev/null || echo "NotFound")

if [[ "$SERVICE_TYPE" == "NotFound" ]]; then
    log_error "Service 'vorpal-registry' not found in namespace '$NAMESPACE'"
    log_error "Please deploy Vorpal first with: ./script/deploy-k8s.sh"
    exit 1
fi

case "$SERVICE_TYPE" in
    LoadBalancer)
        log_info "Service type: LoadBalancer"
        REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
        if [[ -z "$REGISTRY_IP" ]]; then
            # Try hostname (for AWS ELB)
            REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
        fi
        if [[ -z "$REGISTRY_IP" ]]; then
            log_warn "LoadBalancer IP not yet assigned. Waiting..."
            kubectl wait --for=jsonpath='{.status.loadBalancer.ingress}' \
                svc/vorpal-registry -n "$NAMESPACE" --timeout=60s || true
            REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
            if [[ -z "$REGISTRY_IP" ]]; then
                REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
            fi
        fi
        REGISTRY_URL="https://${REGISTRY_IP}:23151"
        ;;
    NodePort)
        log_info "Service type: NodePort"
        NODE_PORT=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.spec.ports[0].nodePort}')
        NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
        if [[ -z "$NODE_IP" ]]; then
            log_warn "No external IP found, using internal IP"
            NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
        fi
        REGISTRY_URL="https://${NODE_IP}:${NODE_PORT}"
        ;;
    ClusterIP)
        log_warn "Service type: ClusterIP (internal only)"
        log_info "You'll need to use kubectl port-forward to access the registry"
        log_info "Run in a separate terminal: kubectl port-forward -n $NAMESPACE svc/vorpal-registry 23151:23151"
        REGISTRY_URL="https://localhost:23151"
        ;;
    *)
        log_error "Unknown service type: $SERVICE_TYPE"
        exit 1
        ;;
esac

if [[ -z "$REGISTRY_IP" ]] && [[ "$SERVICE_TYPE" != "ClusterIP" ]]; then
    log_error "Could not determine registry IP address"
    exit 1
fi

log_info "Registry URL: ${REGISTRY_URL}"
echo ""

# Get API token
log_info "Getting service authentication token..."

if ! kubectl get secret vorpal-tls -n "$NAMESPACE" &> /dev/null; then
    log_error "Secret 'vorpal-tls' not found in namespace '$NAMESPACE'"
    log_error "Please ensure Vorpal was deployed correctly"
    exit 1
fi

API_TOKEN=$(kubectl get secret vorpal-tls -n "$NAMESPACE" -o jsonpath='{.data.service\.secret}' | base64 -d)

if [[ -z "$API_TOKEN" ]]; then
    log_error "Could not retrieve API token from secret"
    exit 1
fi

log_info "API token retrieved ✓"
echo ""

# Create configuration
log_info "Creating user configuration..."

mkdir -p "$CONFIG_DIR"

if [[ -f "$CONFIG_FILE" ]]; then
    log_warn "Configuration file already exists: $CONFIG_FILE"
    read -p "Overwrite? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_info "Keeping existing configuration"
        log_info "To manually update, edit: $CONFIG_FILE"
        exit 0
    fi
    # Backup existing config
    cp "$CONFIG_FILE" "${CONFIG_FILE}.backup.$(date +%Y%m%d_%H%M%S)"
    log_info "Backed up existing config"
fi

cat > "$CONFIG_FILE" <<EOF
# Vorpal User Configuration
# Generated on $(date)
# Source: Kubernetes cluster namespace '$NAMESPACE'

# Registry service endpoint
registry = "${REGISTRY_URL}"

# API token for authentication
api_token = "${API_TOKEN}"
EOF

chmod 600 "$CONFIG_FILE"

log_info "Configuration created: $CONFIG_FILE ✓"
echo ""

# Optional: Extract CA certificate
log_info "Extracting CA certificate (optional for TLS verification)..."

CA_CERT_PATH="${CONFIG_DIR}/ca.pem"
kubectl get secret vorpal-tls -n "$NAMESPACE" -o jsonpath='{.data.ca\.pem}' | base64 -d > "$CA_CERT_PATH"
chmod 644 "$CA_CERT_PATH"

log_info "CA certificate saved to: $CA_CERT_PATH"
echo ""

# Display summary
echo "╔════════════════════════════════════════════════════════════╗"
echo "║                    Setup Complete! ✓                       ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""
echo "Configuration:"
echo "  Location:  $CONFIG_FILE"
echo "  Registry:  $REGISTRY_URL"
echo "  Token:     ${API_TOKEN:0:20}... (saved)"
echo ""

# Service-specific instructions
if [[ "$SERVICE_TYPE" == "ClusterIP" ]]; then
    echo "⚠️  Note: Using ClusterIP service"
    echo "   Before building, run this in a separate terminal:"
    echo "   kubectl port-forward -n $NAMESPACE svc/vorpal-registry 23151:23151"
    echo ""
fi

# Test instructions
echo "Test your configuration:"
echo "  1. Initialize a test project:"
echo "     mkdir -p ~/vorpal-test && cd ~/vorpal-test"
echo "     vorpal artifact init"
echo ""
echo "  2. Build an artifact:"
echo "     vorpal artifact make \"vorpal\" ."
echo ""
echo "  3. Check cluster status:"
echo "     kubectl get pods -n $NAMESPACE"
echo ""

# Advanced usage
cat <<'EOF'
Advanced Usage:
  • View configuration:     cat ~/.config/vorpal/Vorpal.toml
  • Check registry logs:    kubectl logs -n vorpal -l component=registry
  • Check worker logs:      kubectl logs -n vorpal -l component=worker
  • Scale workers:          kubectl scale deployment vorpal-worker-aarch64-linux -n vorpal --replicas=5
  
  • Environment override:   VORPAL_REGISTRY=https://other:23151 vorpal artifact make "vorpal" .
  • Project config:         Create ./Vorpal.toml in your project directory
  
  • Port forward:           kubectl port-forward -n vorpal svc/vorpal-registry 23151:23151

For detailed documentation, see:
  • LOCAL_CLIENT_SETUP.md - Complete local setup guide
  • K8S_DEPLOYMENT.md - Kubernetes deployment guide
  • REMOTE_BUILD_GUIDE.md - Remote build system documentation
EOF

echo ""
log_info "You're ready to build with Vorpal! 🚀"
