variable "catalog_path" {
  type = string
}

variable "prefix" {
  type = string
}

variable "project_id" {
  type = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "Supply a 6–30 character Google Cloud project ID."
  }
}

variable "region" {
  type = string
  validation {
    condition     = can(regex("^[a-z]+-[a-z]+[0-9]+$", var.region))
    error_message = "Supply a Google Cloud region, for example us-central1."
  }
}

module "catalog" {
  source  = "../catalog"
  catalog = jsondecode(file(var.catalog_path))
  prefix  = var.prefix
}

locals {
  resources = module.catalog.resources
}

resource "google_storage_bucket" "bucket" {
  for_each                    = local.resources.bucket
  project                     = var.project_id
  name                        = each.value.id
  location                    = upper(var.region)
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false
}

resource "google_secret_manager_secret" "secret" {
  for_each            = local.resources.secret
  project             = var.project_id
  secret_id           = each.value.id
  deletion_protection = true

  replication {
    auto {}
  }
}
