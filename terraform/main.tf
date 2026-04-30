# ─────────────────────────────────────────────────────────────
#  Terraform — GKE Autopilot Cluster + Artifact Registry
#  Provider: Google Cloud Platform
#  Region: asia-south1 (Mumbai — closest to Jaipur)
# ─────────────────────────────────────────────────────────────

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  # Remote state stored in GCS bucket (free tier)
  # Create bucket first: gsutil mb gs://-tfstate
  backend "gcs" {
    bucket = "project-30ac2da9-11fd-4907-94f-tfstate"   # ← UPDATE THIS
    prefix = "cicd/state"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# ── Enable Required APIs ───────────────────────────────────────
resource "google_project_service" "apis" {
  for_each = toset([
    "container.googleapis.com",          # GKE
    "artifactregistry.googleapis.com",   # Artifact Registry
    "cloudresourcemanager.googleapis.com"
  ])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# ── VPC Network ───────────────────────────────────────────────
resource "google_compute_network" "vpc" {
  name                    = "${var.project_id}-vpc"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

resource "google_compute_subnetwork" "subnet" {
  name          = "${var.project_id}-subnet"
  ip_cidr_range = "10.0.0.0/18"
  region        = var.region
  network       = google_compute_network.vpc.id

  secondary_ip_range {
    range_name    = "pod-ranges"
    ip_cidr_range = "192.168.0.0/18"
  }

  secondary_ip_range {
    range_name    = "service-ranges"
    ip_cidr_range = "192.168.64.0/18"
  }
}

# ── GKE Autopilot Cluster ─────────────────────────────────────
resource "google_container_cluster" "gke" {
  name     = var.cluster_name
  location = var.region

  # Autopilot — fully managed, scales to zero, free tier eligible
  enable_autopilot = true

  network    = google_compute_network.vpc.name
  subnetwork = google_compute_subnetwork.subnet.name

  ip_allocation_policy {
    cluster_secondary_range_name  = "pod-ranges"
    services_secondary_range_name = "service-ranges"
  }

  # Delete default node pool (autopilot manages its own)
  lifecycle {
    ignore_changes = [initial_node_count]
  }

  depends_on = [google_project_service.apis]
}

# ── Artifact Registry ─────────────────────────────────────────
resource "google_artifact_registry_repository" "repo" {
  location      = var.region
  repository_id = var.registry_name
  format        = "DOCKER"
  description   = "CI/CD Docker image registry"
  depends_on    = [google_project_service.apis]
}
