data "google_project" "current" {
  project_id = var.project_id
}

locals {
  pubsub_agent = "serviceAccount:service-${data.google_project.current.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

resource "google_pubsub_topic" "topic" {
  for_each = local.resources.topic
  project  = var.project_id
  name     = each.value.id
}

resource "google_pubsub_topic" "dead_letter" {
  for_each = local.resources.subscription
  project  = var.project_id
  name     = each.value.dead_letter_id
}

resource "google_pubsub_subscription" "dead_letter" {
  for_each                   = google_pubsub_topic.dead_letter
  project                    = var.project_id
  name                       = each.value.name
  topic                      = each.value.id
  message_retention_duration = "1209600s"

  expiration_policy {
    ttl = ""
  }
}

resource "google_pubsub_topic_iam_member" "forward" {
  for_each = google_pubsub_topic.dead_letter
  project  = var.project_id
  topic    = each.value.name
  role     = "roles/pubsub.publisher"
  member   = local.pubsub_agent
}

resource "google_pubsub_subscription" "subscription" {
  for_each = local.resources.subscription
  project  = var.project_id
  name     = each.value.id
  topic    = google_pubsub_topic.topic[each.value.topic].id

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.dead_letter[each.key].id
    max_delivery_attempts = 5
  }

  expiration_policy {
    ttl = ""
  }

  depends_on = [google_pubsub_subscription.dead_letter, google_pubsub_topic_iam_member.forward]
}

resource "google_pubsub_subscription_iam_member" "acknowledge" {
  for_each     = google_pubsub_subscription.subscription
  project      = var.project_id
  subscription = each.value.name
  role         = "roles/pubsub.subscriber"
  member       = local.pubsub_agent
}
