# 🚀 Deploy CI/CD Pipeline — 100% from GCP Cloud Shell
### No local setup. No laptop storage. Everything runs on GCP.

---

## What is Cloud Shell?
- Free Linux VM provided by GCP
- Has **gcloud, kubectl, Terraform, Docker, git** pre-installed
- 5GB persistent home directory
- Access from any browser at: **shell.cloud.google.com**

---

## Architecture (Everything on GCP)

```
Your Browser
    │
    ▼
┌─────────────────────────────────────────────────────┐
│  GCP Cloud Shell (free VM — your "laptop")          │
│  ├── git clone your repo                            │
│  ├── terraform apply → provisions GKE              │
│  ├── docker build + push → Artifact Registry       │
│  └── kubectl apply → deploys to GKE                │
└─────────────────────────────────────────────────────┘
         │                        │
         ▼                        ▼
┌────────────────┐    ┌───────────────────────┐
│ Artifact       │    │ GKE Autopilot Cluster │
│ Registry       │───►│ cicd-demo-app         │
│ (Docker imgs)  │    │ Public IP: XX.XX.XX   │
└────────────────┘    └───────────────────────┘

Note: Jenkins runs inside GKE as a pod (not on your laptop!)
```

---

## PHASE 1 — Open Cloud Shell & Clone Repo

### Step 1: Open Cloud Shell
```
Go to: shell.cloud.google.com
OR
Go to: console.cloud.google.com → click the >_ icon top right
```

### Step 2: Create GCP Project (if not done)
```bash
# List existing projects
gcloud projects list

# Create new project
gcloud projects create cicd-demo-vaibhav --name="CICD Demo"

# Set it as active
gcloud config set project cicd-demo-vaibhav
```

### Step 3: Clone Your Repo into Cloud Shell
```bash
# If you already pushed to GitHub:
git clone https://github.com/YOUR_USERNAME/cicd-gcp-pipeline.git
cd cicd-gcp-pipeline

# OR — upload the zip directly to Cloud Shell:
# Click the ⋮ (3 dots) menu in Cloud Shell → Upload
# Then:
unzip cicd-gcp-project.zip
cd cicd-gcp
```

---

## PHASE 2 — Terraform: Provision GKE from Cloud Shell

### Step 1: Enable Billing
```bash
# Check billing is linked (required for GKE)
gcloud billing accounts list
# Note your ACCOUNT_ID (format: XXXXXX-XXXXXX-XXXXXX)

gcloud billing projects link cicd-demo-vaibhav \
  --billing-account=YOUR_ACCOUNT_ID
```

### Step 2: Update Your Project ID
```bash
export PROJECT_ID=$(gcloud config get-value project)
echo "Your project ID: $PROJECT_ID"

# Auto-update all config files in one command
sed -i "s/YOUR_PROJECT_ID/$PROJECT_ID/g" \
    terraform/terraform.tfvars \
    terraform/main.tf \
    jenkins/Jenkinsfile \
    k8s/deployment.yaml \
    scripts/gcp-setup.sh

echo "✅ All files updated with project ID: $PROJECT_ID"
```

### Step 3: Create Terraform State Bucket
```bash
gsutil mb -l asia-south1 gs://${PROJECT_ID}-tfstate
gsutil versioning set on gs://${PROJECT_ID}-tfstate
echo "✅ State bucket created"
```

### Step 4: Run Terraform
```bash
cd terraform

# Initialize
terraform init

# Preview what will be created
terraform plan

# Create GKE cluster + Artifact Registry + VPC
# Type 'yes' when prompted
terraform apply
```

**This takes ~5 minutes.** At the end you'll see:
```
Outputs:
gke_connect_command    = "gcloud container clusters get-credentials..."
artifact_registry_url  = "asia-south1-docker.pkg.dev/YOUR_PROJECT/cicd-repo"
full_image_name        = "asia-south1-docker.pkg.dev/YOUR_PROJECT/cicd-repo/cicd-demo-app"
```

### Step 5: Connect kubectl to GKE
```bash
cd ..   # back to project root

gcloud container clusters get-credentials cicd-cluster \
    --region=asia-south1 \
    --project=$PROJECT_ID

# Verify
kubectl get nodes
# Should show nodes as Ready
```

---

## PHASE 3 — Deploy Jenkins on GKE (not your laptop!)

Jenkins runs as a pod inside your GKE cluster.

### Step 1: Create Jenkins namespace
```bash
kubectl create namespace jenkins
```

### Step 2: Deploy Jenkins on GKE
```bash
# Create Jenkins deployment on GKE
cat <<EOF | kubectl apply -f -
apiVersion: apps/v1
kind: Deployment
metadata:
  name: jenkins
  namespace: jenkins
spec:
  replicas: 1
  selector:
    matchLabels:
      app: jenkins
  template:
    metadata:
      labels:
        app: jenkins
    spec:
      serviceAccountName: jenkins
      containers:
        - name: jenkins
          image: jenkins/jenkins:lts
          ports:
            - containerPort: 8080
            - containerPort: 50000
          volumeMounts:
            - name: jenkins-home
              mountPath: /var/jenkins_home
          resources:
            requests:
              memory: "512Mi"
              cpu: "500m"
            limits:
              memory: "1Gi"
              cpu: "1000m"
      volumes:
        - name: jenkins-home
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: jenkins-svc
  namespace: jenkins
spec:
  type: LoadBalancer
  selector:
    app: jenkins
  ports:
    - name: web
      port: 8080
      targetPort: 8080
    - name: agent
      port: 50000
      targetPort: 50000
---
apiVersion: v1
kind: ServiceAccount
metadata:
  name: jenkins
  namespace: jenkins
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: jenkins-admin
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: ServiceAccount
    name: jenkins
    namespace: jenkins
EOF
```

### Step 3: Wait for Jenkins External IP
```bash
# Run this and wait until EXTERNAL-IP is assigned (~2 mins)
kubectl get svc jenkins-svc -n jenkins -w

# Once you see an IP, press Ctrl+C
# Open Jenkins at: http://EXTERNAL-IP:8080
```

### Step 4: Get Jenkins Admin Password
```bash
# Get the Jenkins pod name
JENKINS_POD=$(kubectl get pods -n jenkins -l app=jenkins -o jsonpath='{.items[0].metadata.name}')

# Get initial admin password
kubectl exec -n jenkins $JENKINS_POD -- \
    cat /var/jenkins_home/secrets/initialAdminPassword
```

---

## PHASE 4 — Build & Deploy App from Cloud Shell

While Jenkins is setting up, manually deploy the app first to verify everything works.

### Step 1: Authenticate Docker to Artifact Registry
```bash
gcloud auth configure-docker asia-south1-docker.pkg.dev --quiet
```

### Step 2: Build & Push Docker Image
```bash
# Build the image
docker build \
    -t asia-south1-docker.pkg.dev/$PROJECT_ID/cicd-repo/cicd-demo-app:latest \
    -f Dockerfile \
    .

# Push to Artifact Registry
docker push asia-south1-docker.pkg.dev/$PROJECT_ID/cicd-repo/cicd-demo-app:latest

echo "✅ Image pushed to Artifact Registry"
```

### Step 3: Update deployment.yaml with your project ID
```bash
# Already done in Phase 2 Step 2, verify it:
grep "image:" k8s/deployment.yaml
# Should show your project ID in the image URL
```

### Step 4: Deploy to GKE
```bash
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml
kubectl apply -f k8s/hpa.yaml

# Watch pods come up
kubectl get pods -w
# Wait until STATUS = Running, then Ctrl+C
```

### Step 5: Get Your Live Public URL
```bash
kubectl get service cicd-demo-app-svc -w
# Wait for EXTERNAL-IP column to fill in (~2 mins)
# Press Ctrl+C once IP appears

APP_IP=$(kubectl get svc cicd-demo-app-svc -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "🌍 Your app is live at: http://$APP_IP"

# Test it
curl http://$APP_IP/health
# {"status": "healthy"} ✅
curl http://$APP_IP/
# {"status":"ok","message":"DevOps CI/CD Pipeline Demo",...} ✅
```

---

## PHASE 5 — Configure Jenkins Pipeline (runs on GKE)

### Step 1: Setup Jenkins
1. Open `http://JENKINS_EXTERNAL_IP:8080`
2. Paste the admin password from Phase 3 Step 4
3. Click **Install suggested plugins**
4. Create your admin user

### Step 2: Install Extra Plugins
```
Manage Jenkins → Plugins → Available → search and install:
✅ Docker Pipeline
✅ SonarQube Scanner
✅ Google Cloud SDK  (or use gcloud from path)
```

### Step 3: Add GCP Credentials to Jenkins

Since Jenkins runs on GKE, it already has GKE access via the ServiceAccount.
You only need Docker auth:
```bash
# In Cloud Shell — create a JSON key for Jenkins
gcloud iam service-accounts create jenkins-sa \
    --display-name="Jenkins SA" 2>/dev/null || true

gcloud projects add-iam-policy-binding $PROJECT_ID \
    --member="serviceAccount:jenkins-sa@$PROJECT_ID.iam.gserviceaccount.com" \
    --role="roles/artifactregistry.writer" --quiet

gcloud projects add-iam-policy-binding $PROJECT_ID \
    --member="serviceAccount:jenkins-sa@$PROJECT_ID.iam.gserviceaccount.com" \
    --role="roles/container.developer" --quiet

gcloud iam service-accounts keys create jenkins-sa-key.json \
    --iam-account="jenkins-sa@$PROJECT_ID.iam.gserviceaccount.com"

cat jenkins-sa-key.json   # Copy this content
```

In Jenkins UI:
```
Manage Jenkins → Credentials → Global → Add Credential
  Kind:   Secret file
  File:   paste/upload jenkins-sa-key.json content
  ID:     gcp-service-account-key
```

### Step 4: Create Pipeline Job
```
Jenkins → New Item → cicd-gcp-pipeline → Pipeline
→ Pipeline script from SCM
→ SCM: Git
→ Repository URL: https://github.com/YOUR_USERNAME/cicd-gcp-pipeline
→ Script Path: jenkins/Jenkinsfile
→ Save → Build Now
```

---

## PHASE 6 — Automate with GitHub Webhook

Every `git push` triggers the pipeline automatically:

```
GitHub repo → Settings → Webhooks → Add webhook
  Payload URL: http://JENKINS_EXTERNAL_IP:8080/github-webhook/
  Content type: application/json
  Events: Just the push event
  → Add webhook
```

Now every push auto-deploys! 🎉

---

## Daily Workflow (after setup)

```bash
# On Cloud Shell — make a change
nano app/app.py

# Push to GitHub
git add . && git commit -m "feat: update app"
git push origin main

# Jenkins auto-triggers, watch it:
# http://JENKINS_IP:8080

# Verify deployment
kubectl rollout status deployment/cicd-demo-app
kubectl get pods
```

---

## Useful Cloud Shell Commands

```bash
# Check everything is running
kubectl get all

# View app logs
kubectl logs -l app=cicd-demo-app --tail=50 -f

# View Jenkins logs
kubectl logs -l app=jenkins -n jenkins --tail=50

# Check image in Artifact Registry
gcloud artifacts docker images list \
    asia-south1-docker.pkg.dev/$PROJECT_ID/cicd-repo

# Manually trigger a redeploy
kubectl rollout restart deployment/cicd-demo-app

# Scale up manually
kubectl scale deployment/cicd-demo-app --replicas=3
```

---

## 💰 Cost (Free Tier)

| Resource | Free |
|---|---|
| Cloud Shell | Always free |
| GKE Autopilot | 1 cluster free |
| Artifact Registry | 500MB free |
| GCS bucket | 5GB free |

**Total: $0/month** within free tier

---

## 🧹 Cleanup

```bash
# Delete all GCP resources (stops any billing)
cd terraform && terraform destroy

# Or delete just the K8s resources
kubectl delete -f k8s/
kubectl delete namespace jenkins
```

---

**Author: Vaibhav Singh Soun | DevOps Engineer | Jaipur, India**
