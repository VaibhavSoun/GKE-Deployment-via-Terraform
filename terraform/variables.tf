# ─────────────────────────────────────────────
#  Variables — update terraform.tfvars instead
# ─────────────────────────────────────────────

variable "project_id" {
  description = "Your GCP Project ID"
  type        = string
}

variable "region" {
  description = "GCP region (Mumbai is closest to Jaipur)"
  type        = string
  default     = "asia-south1"
}

variable "cluster_name" {
  description = "GKE cluster name"
  type        = string
  default     = "cicd-cluster"
}

variable "registry_name" {
  description = "Artifact Registry repository name"
  type        = string
  default     = "cicd-repo"
}
