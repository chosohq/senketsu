variable "postgres" {
  type = object({
    private_subnet_group = string
    security_group_ids   = set(string)
  })
  default = null

  validation {
    condition = var.postgres == null ? true : (
      can(regex("^[a-z][a-z0-9.-]{0,254}$", var.postgres.private_subnet_group)) &&
      !startswith(var.postgres.private_subnet_group, "default") &&
      length(var.postgres.security_group_ids) > 0 &&
      alltrue([for id in var.postgres.security_group_ids : can(regex("^sg-([0-9a-f]{8}|[0-9a-f]{17})$", id))])
    )
    error_message = "PostgreSQL requires a named private DB subnet group and explicit security group IDs."
  }
}

variable "redis" {
  type = object({
    private_subnet_group = string
    security_group_ids   = set(string)
    user_groups          = map(string)
  })
  default = null

  validation {
    condition = var.redis == null ? true : (
      can(regex("^[a-z][a-z0-9-]{0,254}$", var.redis.private_subnet_group)) &&
      !startswith(var.redis.private_subnet_group, "default") &&
      length(var.redis.security_group_ids) > 0 &&
      alltrue([for id in var.redis.security_group_ids : can(regex("^sg-([0-9a-f]{8}|[0-9a-f]{17})$", id))]) &&
      alltrue([for k in keys(local.resources.cache) :
        can(regex("^[a-zA-Z][a-zA-Z0-9]*(-[a-zA-Z0-9]+)*$", var.redis.user_groups[k])) &&
        try(length(var.redis.user_groups[k]) <= 40, false)
      ])
    )
    error_message = "Redis requires a named private cache subnet group, security group IDs and an existing ElastiCache user group per cache."
  }
}

resource "aws_db_instance" "database" {
  for_each                    = var.postgres == null ? {} : local.resources.database
  identifier                  = each.value.id
  db_name                     = "blood"
  engine                      = "postgres"
  engine_version              = "16"
  instance_class              = "db.t4g.micro"
  allocated_storage           = 20
  storage_type                = "gp3"
  storage_encrypted           = true
  publicly_accessible         = false
  db_subnet_group_name        = var.postgres.private_subnet_group
  vpc_security_group_ids      = var.postgres.security_group_ids
  username                    = "bloodadmin"
  manage_master_user_password = true
  backup_retention_period     = 7
  deletion_protection         = true
  final_snapshot_identifier   = "${each.value.id}-final"
}

resource "aws_elasticache_replication_group" "cache" {
  for_each                   = var.redis == null ? {} : local.resources.cache
  replication_group_id       = each.value.id
  description                = each.value.id
  engine                     = "redis"
  engine_version             = "7.1"
  node_type                  = "cache.t4g.micro"
  num_cache_clusters         = 1
  subnet_group_name          = var.redis.private_subnet_group
  security_group_ids         = var.redis.security_group_ids
  user_group_ids             = [var.redis.user_groups[each.key]]
  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  transit_encryption_mode    = "required"
}
