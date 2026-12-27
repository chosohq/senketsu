mock_provider "google" {
  override_during = plan
  mock_data "google_project" {
    defaults = { number = "123456789012" }
  }
  mock_resource "google_secret_manager_secret" {
    defaults = { id = "projects/demo-shop/secrets/shop-dev-secret-mail-token" }
  }
}

override_resource {
  target          = google_pubsub_topic.topic
  override_during = plan
  values          = { id = "projects/demo-shop/topics/shop-dev-topic-order-created" }
}

override_resource {
  target          = google_pubsub_topic.dead_letter
  override_during = plan
  values          = { id = "projects/demo-shop/topics/shop-dev-dlq-send-mail" }
}

variables {
  catalog_path = "../fixture.json"
  prefix       = "shop-dev"
  project_id   = "demo-shop"
  region       = "us-central1"
}

run "private_resources_and_scoped_bindings" {
  command = plan

  assert {
    condition = (
      output.bindings.bucket.order_files == "shop-dev-bucket-order-files" &&
      google_storage_bucket.bucket["order_files"].uniform_bucket_level_access &&
      google_storage_bucket.bucket["order_files"].public_access_prevention == "enforced" &&
      !google_storage_bucket.bucket["order_files"].force_destroy
    )
    error_message = "Uniform bucket-level access and public access prevention are mandatory."
  }

  assert {
    condition = (
      google_pubsub_subscription.subscription["send-mail"].topic == output.bindings.topic["order.created"] &&
      google_pubsub_subscription.subscription["send-mail"].dead_letter_policy[0].dead_letter_topic == google_pubsub_subscription.dead_letter["send-mail"].topic &&
      google_pubsub_subscription.dead_letter["send-mail"].expiration_policy[0].ttl == "" &&
      google_pubsub_topic_iam_member.forward["send-mail"].role == "roles/pubsub.publisher" &&
      google_pubsub_topic_iam_member.forward["send-mail"].member == "serviceAccount:service-123456789012@gcp-sa-pubsub.iam.gserviceaccount.com" &&
      google_pubsub_subscription_iam_member.acknowledge["send-mail"].role == "roles/pubsub.subscriber" &&
      google_pubsub_subscription_iam_member.acknowledge["send-mail"].member == google_pubsub_topic_iam_member.forward["send-mail"].member
    )
    error_message = "A durable DLQ and scoped service-agent grants are required to forward failed deliveries."
  }

  assert {
    condition = (
      length(output.service_bindings.orders) == 2 && length(output.service_bindings.health) == 0 &&
      length(output.service_bindings.mail) == 2 &&
      output.service_bindings.mail[0].role == "roles/pubsub.subscriber" &&
      output.service_bindings.mail[1].resource == "//secretmanager.googleapis.com/${output.bindings.secret.MAIL_TOKEN}" &&
      output.service_bindings.mail[1].role == "roles/secretmanager.secretAccessor"
    )
    error_message = "Do not grant project-wide or cross-service access."
  }

  assert {
    condition = (
      length(google_sql_database_instance.database) == 0 && length(google_redis_cluster.cache) == 0 &&
      output.external.database[0] == "orders" && output.external.cache[0] == "recent" &&
      output.external.config[0] == "FROM_ADDRESS" && output.cron_plan.cleanup.timezone == "UTC"
    )
    error_message = "Databases and caches require opt-in; config and cron are plans only."
  }
}

run "private_data_opt_in" {
  command = plan
  variables {
    postgres_network = "projects/demo-shop/global/networks/db-private"
    redis_network    = "projects/demo-shop/global/networks/cache-private"
  }

  assert {
    condition = (
      !google_sql_database_instance.database["orders"].settings[0].ip_configuration[0].ipv4_enabled &&
      google_sql_database_instance.database["orders"].settings[0].ip_configuration[0].private_network == var.postgres_network &&
      google_sql_database_instance.database["orders"].settings[0].ip_configuration[0].ssl_mode == "ENCRYPTED_ONLY" &&
      google_sql_database_instance.database["orders"].deletion_protection &&
      google_redis_cluster.cache["recent"].psc_configs[0].network == var.redis_network &&
      google_redis_cluster.cache["recent"].authorization_mode == "AUTH_MODE_IAM_AUTH" &&
      google_redis_cluster.cache["recent"].transit_encryption_mode == "TRANSIT_ENCRYPTION_MODE_SERVER_AUTHENTICATION"
    )
    error_message = "PostgreSQL must be private and TLS-only; Redis requires private connectivity, IAM and TLS."
  }
}

run "reject_default_network" {
  command = plan
  variables {
    redis_network = "projects/demo-shop/global/networks/default"
  }
  expect_failures = [var.redis_network]
}
