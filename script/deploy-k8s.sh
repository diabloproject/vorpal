#!/usr/bin/env bash
# Vorpal Kubernetes Deployment Script
# This script helps deploy Vorpal to a Kubernetes cluster

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration
NAMESPACE="${VORPAL_K8S_NAMESPACE:-vorpal}"
IMAGE="${VORPAL_IMAGE:-vorpal:latest}"
KEY_PATH="${VORPAL_KEY_PATH:-/var/lib/vorpal/key}"
MANIFEST="${VORPAL_MANIFEST:-k8s-deployment.yaml}"

# Functions
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_prerequisites() {
    log_info "Checking prerequisites..."
    
    if ! command -v kubectl &> /dev/null; then
        log_error "kubectl not found. Please install kubectl."
        exit 1
    fi
    
    if ! kubectl cluster-info &> /dev/null; then
        log_error "Cannot connect to Kubernetes cluster. Check your kubeconfig."
        exit 1
    fi
    
    if [[ ! -f "$MANIFEST" ]]; then
        log_error "Manifest file not found: $MANIFEST"
        exit 1
    fi
    
    log_info "Prerequisites check passed"
}

generate_keys() {
    log_info "Checking for Vorpal keys..."
    
    if [[ -f "$KEY_PATH/service.secret" ]]; then
        log_info "Keys already exist at $KEY_PATH"
    else
        log_warn "Keys not found. Generating new keys..."
        if command -v vorpal &> /dev/null; then
            vorpal system keys generate
        else
            log_error "vorpal binary not found. Please generate keys manually:"
            log_error "  vorpal system keys generate"
            exit 1
        fi
    fi
}

create_namespace() {
    log_info "Creating namespace: $NAMESPACE"
    
    if kubectl get namespace "$NAMESPACE" &> /dev/null; then
        log_warn "Namespace $NAMESPACE already exists"
    else
        kubectl create namespace "$NAMESPACE"
        kubectl label namespace "$NAMESPACE" name="$NAMESPACE"
    fi
}

create_tls_secret() {
    log_info "Creating TLS secret..."
    
    if kubectl get secret vorpal-tls -n "$NAMESPACE" &> /dev/null; then
        log_warn "Secret vorpal-tls already exists. Skipping."
        return
    fi
    
    if [[ ! -f "$KEY_PATH/ca.pem" ]] || \
       [[ ! -f "$KEY_PATH/service.pem" ]] || \
       [[ ! -f "$KEY_PATH/service.key" ]] || \
       [[ ! -f "$KEY_PATH/service.secret" ]]; then
        log_error "TLS files not found in $KEY_PATH"
        log_error "Please run: vorpal system keys generate"
        exit 1
    fi
    
    kubectl create secret generic vorpal-tls \
        --namespace="$NAMESPACE" \
        --from-file=ca.pem="$KEY_PATH/ca.pem" \
        --from-file=service.pem="$KEY_PATH/service.pem" \
        --from-file=service.key="$KEY_PATH/service.key" \
        --from-file=service.secret="$KEY_PATH/service.secret"
    
    log_info "TLS secret created successfully"
}

update_image() {
    log_info "Updating image in manifest to: $IMAGE"
    
    if [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        sed -i '' "s|image: vorpal:.*|image: $IMAGE|g" "$MANIFEST"
    else
        # Linux
        sed -i "s|image: vorpal:.*|image: $IMAGE|g" "$MANIFEST"
    fi
}

deploy_manifests() {
    log_info "Deploying Vorpal to Kubernetes..."
    
    kubectl apply -f "$MANIFEST"
    
    log_info "Deployment submitted. Waiting for rollout..."
}

wait_for_deployment() {
    log_info "Waiting for deployments to be ready..."
    
    kubectl rollout status deployment/vorpal-registry -n "$NAMESPACE" --timeout=5m || true
    kubectl rollout status deployment/vorpal-worker-aarch64-linux -n "$NAMESPACE" --timeout=5m || true
    kubectl rollout status deployment/vorpal-worker-x86-64-linux -n "$NAMESPACE" --timeout=5m || true
}

get_registry_endpoint() {
    log_info "Getting registry service endpoint..."
    
    SERVICE_TYPE=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.spec.type}')
    
    case "$SERVICE_TYPE" in
        LoadBalancer)
            log_info "Service type: LoadBalancer"
            REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
            if [[ -z "$REGISTRY_IP" ]]; then
                REGISTRY_IP=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
            fi
            if [[ -z "$REGISTRY_IP" ]]; then
                log_warn "LoadBalancer IP not yet assigned. Check with: kubectl get svc -n $NAMESPACE"
            else
                echo -e "\n${GREEN}Registry endpoint: https://${REGISTRY_IP}:23151${NC}\n"
            fi
            ;;
        NodePort)
            log_info "Service type: NodePort"
            NODE_PORT=$(kubectl get svc vorpal-registry -n "$NAMESPACE" -o jsonpath='{.spec.ports[0].nodePort}')
            NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
            if [[ -z "$NODE_IP" ]]; then
                NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
            fi
            echo -e "\n${GREEN}Registry endpoint: https://${NODE_IP}:${NODE_PORT}${NC}\n"
            ;;
        ClusterIP)
            log_info "Service type: ClusterIP (internal only)"
            echo -e "\n${GREEN}Registry endpoint (internal): https://vorpal-registry.${NAMESPACE}.svc.cluster.local:23151${NC}\n"
            ;;
    esac
}

show_status() {
    log_info "Current deployment status:"
    echo ""
    kubectl get all -n "$NAMESPACE"
}

configure_client() {
    log_info "Client configuration:"
    
    API_TOKEN=$(cat "$KEY_PATH/service.secret" 2>/dev/null || echo "N/A")
    
    cat <<EOF

To configure your local Vorpal client, create or update ~/.config/vorpal/Vorpal.toml:

registry = "https://<REGISTRY_ENDPOINT>:23151"
api_token = "$API_TOKEN"

Or use environment variables:

export VORPAL_REGISTRY="https://<REGISTRY_ENDPOINT>:23151"
export VORPAL_API_TOKEN="$API_TOKEN"

Then build with:

vorpal artifact make "vorpal" .

EOF
}

# Main execution
main() {
    log_info "Vorpal Kubernetes Deployment"
    echo ""
    
    check_prerequisites
    generate_keys
    create_namespace
    create_tls_secret
    
    if [[ "$IMAGE" != "vorpal:latest" ]]; then
        update_image
    fi
    
    deploy_manifests
    wait_for_deployment
    show_status
    echo ""
    get_registry_endpoint
    configure_client
    
    log_info "Deployment complete!"
}

# Handle script arguments
case "${1:-deploy}" in
    deploy)
        main
        ;;
    status)
        show_status
        ;;
    endpoint)
        get_registry_endpoint
        ;;
    delete)
        log_warn "Deleting Vorpal deployment..."
        kubectl delete -f "$MANIFEST" || true
        log_info "Deleted"
        ;;
    clean)
        log_warn "Cleaning up Vorpal namespace..."
        kubectl delete namespace "$NAMESPACE" || true
        log_info "Cleaned up"
        ;;
    help|--help|-h)
        cat <<EOF
Vorpal Kubernetes Deployment Script

Usage: $0 [command]

Commands:
  deploy      Deploy Vorpal to Kubernetes (default)
  status      Show current deployment status
  endpoint    Show registry endpoint
  delete      Delete Vorpal deployment (keep namespace)
  clean       Delete everything including namespace
  help        Show this help message

Environment Variables:
  VORPAL_K8S_NAMESPACE    Kubernetes namespace (default: vorpal)
  VORPAL_IMAGE            Docker image to deploy (default: vorpal:latest)
  VORPAL_KEY_PATH         Path to Vorpal keys (default: /var/lib/vorpal/key)
  VORPAL_MANIFEST         Path to manifest file (default: k8s-deployment.yaml)

Examples:
  # Deploy with custom image
  VORPAL_IMAGE=gcr.io/myproject/vorpal:v1.0.0 $0

  # Deploy to custom namespace
  VORPAL_K8S_NAMESPACE=prod-vorpal $0

  # Check status
  $0 status

  # Clean up
  $0 clean

EOF
        ;;
    *)
        log_error "Unknown command: $1"
        echo "Run '$0 help' for usage information"
        exit 1
        ;;
esac
