output "service_bindings" {
  value = { for service in module.catalog.services : service => concat(
    [for name, bucket in google_storage_bucket.bucket :
      { resource = "//storage.googleapis.com/projects/_/buckets/${bucket.name}", role = "roles/storage.objectUser" }
    if local.resources.bucket[name].service == service],
    [for name, topic in google_pubsub_topic.topic :
      { resource = "//pubsub.googleapis.com/${topic.id}", role = "roles/pubsub.publisher" }
    if local.resources.topic[name].service == service],
    [for name, sub in google_pubsub_subscription.subscription :
      { resource = "//pubsub.googleapis.com/${sub.id}", role = "roles/pubsub.subscriber" }
    if local.resources.subscription[name].service == service],
    [for name, secret in google_secret_manager_secret.secret :
      { resource = "//secretmanager.googleapis.com/${secret.id}", role = "roles/secretmanager.secretAccessor" }
    if local.resources.secret[name].service == service]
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
