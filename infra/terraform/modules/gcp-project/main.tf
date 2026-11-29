terraform {
  required_providers {
    google = { source = "hashicorp/google", version = "~> 6.0" }
  }
}

# GCP Data/ML tier: project + networking + GKE inference cluster + BigQuery.
# Structured as a clean modular wrapper; the GCP provider works the same way
# as AWS/Azure — the pattern (env stack → modules) is what matters.

variable "project_id" { type = string }
variable "region"     { type = string; default = "europe-west1" }
variable "labels"     { type = map(string); default = {} }

resource "google_project" "this" {
  name            = "platform-data-ml"
  project_id      = var.project_id
  org_id          = null
  billing_account = var.billing_account
  labels          = var.labels
}

variable "billing_account" { type = string; sensitive = true }

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "bigquery.googleapis.com",
    "secretmanager.googleapis.com",
    "aiplatform.googleapis.com",
  ])
  project = google_project.this.project_id
  service = each.value

  disable_on_destroy = false
}

# Private-only GKE inference cluster (no public endpoint)
resource "google_container_cluster" "inference" {
  name     = "platform-inference"
  location = "${var.region}-b"
  project  = google_project.this.project_id

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = true
    master_ipv4_cidr_block  = "172.16.0.0/28"
  }

  # GKE Autopilot: Google manages nodes entirely — we only define workloads.
  # Suits the inference tier: no node ops, pay-per-pod.
  enable_autopilot = true

  release_channel {
    channel = "REGULAR"   # automatic patching, never fall behind security updates
  }
}

resource "google_bigquery_dataset" "analytics" {
  project    = google_project.this.project_id
  dataset_id = "platform_analytics"
  location   = "EU"    # EU only — data residency requirement
  labels     = var.labels
}

output "gke_endpoint"       { value = google_container_cluster.inference.endpoint }
output "bq_dataset"         { value = google_bigquery_dataset.analytics.dataset_id }
