# ─────────────────────────────────────────────
#  Outputs — printed after terraform apply
# ─────────────────────────────────────────────

output "gke_cluster_name" {
  description = "GKE cluster name"
  value       = google_container_cluster.gke.name
}

output "gke_connect_command" {
  description = "Run this to connect kubectl to your cluster"
  value       = "gcloud container clusters get-credentials ${google_container_cluster.gke.name} --region ${var.region} --project ${var.project_id}"
}

output "artifact_registry_url" {
  description = "Your Docker image registry URL"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${var.registry_name}"
}

output "full_image_name" {
  description = "Use this as your image name in Jenkinsfile + deployment.yaml"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${var.registry_name}/cicd-demo-app"
}
