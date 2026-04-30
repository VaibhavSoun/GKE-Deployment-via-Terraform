#!/bin/bash
# ─────────────────────────────────────────────────────────────
#  GCP Setup Script — Run this ONCE to bootstrap everything
#  Usage: chmod +x scripts/gcp-setup.sh && ./scripts/gcp-setup.sh
# ─────────────────────────────────────────────────────────────

set -e

# ── CONFIGURE THESE ───────────────────────────────────────────
PROJECT_ID="project-30ac2da9-11fd-4907-94f"      # ← UPDATE THIS
REGION="asia-south1"
CLUSTER_NAME="cicd-cluster"
REGISTRY_NAME="cicd-repo"
SA_NAME="jenkins-cicd-sa"         # Service account for Jenkins
# ─────────────────────────────────────────────────────────────

GREEN='\033[0;32m'; CYAN='\033[0;36m'; NC='\033[0m'
log() { echo -e "${CYAN}[GCP]${NC} $1"; }
ok()  { echo -e "${GREEN}[OK]${NC} $1"; }

log "Setting GCP project: $PROJECT_ID"
gcloud config set project $PROJECT_ID

# ── 1. Enable APIs ────────────────────────────────────────────
log "Enabling required APIs..."
gcloud services enable \
    container.googleapis.com \
    artifactregistry.googleapis.com \
    cloudresourcemanager.googleapis.com \
    --quiet
ok "APIs enabled"

# ── 2. Create GCS bucket for Terraform state ─────────────────
log "Creating Terraform state bucket..."
gsutil mb -l $REGION gs://${PROJECT_ID}-tfstate 2>/dev/null || \
    echo "  Bucket already exists — skipping"
gsutil versioning set on gs://${PROJECT_ID}-tfstate
ok "State bucket: gs://${PROJECT_ID}-tfstate"

# ── 3. Run Terraform ──────────────────────────────────────────
log "Running Terraform to provision GKE + Artifact Registry..."
cd terraform
# Update backend bucket in main.tf
sed -i "s/project-30ac2da9-11fd-4907-94f-tfstate/${PROJECT_ID}-tfstate/" main.tf
# Update tfvars
sed -i "s/project-30ac2da9-11fd-4907-94f/${PROJECT_ID}/" terraform.tfvars

terraform init
terraform plan -out=tfplan
terraform apply tfplan
ok "GKE cluster and Artifact Registry created"
cd ..

# ── 4. Connect kubectl to GKE ─────────────────────────────────
log "Connecting kubectl to GKE cluster..."
gcloud container clusters get-credentials $CLUSTER_NAME \
    --region=$REGION \
    --project=$PROJECT_ID
ok "kubectl connected to GKE"

# ── 5. Apply K8s manifests ────────────────────────────────────
log "Applying Kubernetes manifests..."
# Replace project-30ac2da9-11fd-4907-94f in deployment.yaml
sed -i "s/project-30ac2da9-11fd-4907-94f/${PROJECT_ID}/" k8s/deployment.yaml
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml
ok "K8s manifests applied"

# ── 6. Create Jenkins Service Account ────────────────────────
log "Creating GCP service account for Jenkins..."
gcloud iam service-accounts create $SA_NAME \
    --display-name="Jenkins CI/CD Service Account" 2>/dev/null || \
    echo "  Service account already exists"

# Grant required roles
for ROLE in \
    "roles/artifactregistry.writer" \
    "roles/container.developer"; do
    gcloud projects add-iam-policy-binding $PROJECT_ID \
        --member="serviceAccount:${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com" \
        --role="$ROLE" --quiet
done

# Download JSON key for Jenkins
gcloud iam service-accounts keys create jenkins-sa-key.json \
    --iam-account="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
ok "Service account key saved: jenkins-sa-key.json"

# ── 7. Authenticate Docker ────────────────────────────────────
log "Configuring Docker for Artifact Registry..."
gcloud auth configure-docker ${REGION}-docker.pkg.dev --quiet
ok "Docker authenticated"

# ── Done! ─────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}═══════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  ✓ GCP Setup Complete!${NC}"
echo -e "${GREEN}═══════════════════════════════════════════════════${NC}"
echo ""
echo "  GKE Cluster:    $CLUSTER_NAME ($REGION)"
echo "  Registry:       ${REGION}-docker.pkg.dev/${PROJECT_ID}/${REGISTRY_NAME}"
echo "  SA Key:         ./jenkins-sa-key.json  ← Upload to Jenkins credentials"
echo ""
echo "  Next: Add jenkins-sa-key.json to Jenkins as 'gcp-service-account-key'"
echo "  Then push a commit to trigger the pipeline!"
echo ""
