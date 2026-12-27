variable "postgres_network" {
  type    = string
  default = null

  validation {
    condition = var.postgres_network == null ? true : (
      can(regex(local.network_pattern, var.postgres_network)) && !endswith(var.postgres_network, "/default")
    )
    error_message = "PostgreSQL needs an explicit non-default projects/PROJECT/global/networks/NETWORK with private services access."
  }
}

variable "redis_network" {
  type    = string
  default = null

  validation {
    condition = var.redis_network == null ? true : (
      can(regex(local.network_pattern, var.redis_network)) && !endswith(var.redis_network, "/default")
    )
    error_message = "Redis needs an explicit non-default projects/PROJECT/global/networks/NETWORK with a service connection policy."
  }
}

locals {
  network_pattern = "^projects/([a-z][a-z0-9-]{4,28}[a-z0-9]|[0-9]+)/global/networks/[a-z]([a-z0-9-]{0,61}[a-z0-9])?$"
}

resource "google_sql_database_instance" "database" {
  for_each            = var.postgres_network == null ? {} : local.resources.database
  project             = var.project_id
  region              = var.region
  name                = each.value.id
  database_version    = "POSTGRES_16"
  deletion_protection = true

  settings {
    edition                     = "ENTERPRISE"
    tier                        = "db-custom-1-3840"
    deletion_protection_enabled = true

    ip_configuration {
      ipv4_enabled    = false
      private_network = var.postgres_network
      ssl_mode        = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
    }
  }
}

resource "google_sql_database" "database" {
  for_each        = google_sql_database_instance.database
  project         = var.project_id
  instance        = each.value.name
  name            = "blood"
  deletion_policy = "PREVENT"
}

resource "google_redis_cluster" "cache" {
  for_each                    = var.redis_network == null ? {} : local.resources.cache
  project                     = var.project_id
  region                      = var.region
  name                        = each.value.id
  shard_count                 = 1
  replica_count               = 1
  node_type                   = "REDIS_SHARED_CORE_NANO"
  authorization_mode          = "AUTH_MODE_IAM_AUTH"
  transit_encryption_mode     = "TRANSIT_ENCRYPTION_MODE_SERVER_AUTHENTICATION"
  deletion_protection_enabled = true

  psc_configs {
    network = var.redis_network
  }
}
