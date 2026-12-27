locals {
  object_permissions = {
    read = "storage.objects.get", write = "storage.objects.create", delete = "storage.objects.delete", list = "storage.objects.list"
  }
}

output "service_bindings" {
  value = { for service, grants in module.catalog.permissions : service => concat(
    [for name, actions in grants.bucket : {
      resource    = "//storage.googleapis.com/projects/_/buckets/${google_storage_bucket.bucket[name].name}"
      role        = null
      permissions = sort([for action in actions : local.object_permissions[action]])
    }],
    [for name in keys(grants.topic) :
      { resource = "//pubsub.googleapis.com/${google_pubsub_topic.topic[name].id}", role = "roles/pubsub.publisher" }
    ],
    [for name in keys(grants.subscription) :
      { resource = "//pubsub.googleapis.com/${google_pubsub_subscription.subscription[name].id}", role = "roles/pubsub.subscriber" }
    ],
    [for name in keys(grants.secret) :
      { resource = "//secretmanager.googleapis.com/${google_secret_manager_secret.secret[name].id}", role = "roles/secretmanager.secretAccessor" }
    ]
  ) }
}

output "cron_plan" {
  value = module.catalog.cron_plan
}

output "external" {
  value = {
    database = var.postgres_network == null ? keys(local.resources.database) : []
    cache    = var.redis_network == null ? keys(local.resources.cache) : []
    config   = keys(local.resources.config)
  }
}

output "bindings" {
  value = {
    bucket       = { for k, v in google_storage_bucket.bucket : k => v.name }
    topic        = { for k, v in google_pubsub_topic.topic : k => v.id }
    subscription = { for k, v in google_pubsub_subscription.subscription : k => v.id }
    dead_letter  = { for k, v in google_pubsub_subscription.dead_letter : k => v.id }
    secret       = { for k, v in google_secret_manager_secret.secret : k => v.id }
    database     = { for k, v in google_sql_database_instance.database : k => v.private_ip_address }
    cache        = { for k, v in google_redis_cluster.cache : k => v.discovery_endpoints }
  }
}
