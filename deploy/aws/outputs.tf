locals {
  statements = { for service in module.catalog.services : service => concat(
    flatten([for name, bucket in aws_s3_bucket.bucket : [
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = bucket.arn },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"], Resource = "${bucket.arn}/*" }
    ] if local.resources.bucket[name].service == service]),
    [for name, topic in aws_sns_topic.topic :
      { Effect = "Allow", Action = ["sns:Publish"], Resource = topic.arn }
    if local.resources.topic[name].service == service],
    [for name, queue in aws_sqs_queue.subscription :
      { Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility"], Resource = queue.arn }
    if local.resources.subscription[name].service == service],
    [for name, secret in aws_secretsmanager_secret.secret :
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = secret.arn }
    if local.resources.secret[name].service == service]
  ) }
}

output "service_policies" {
  value = { for service, statements in local.statements : service => jsonencode({
    Version   = "2012-10-17"
    Statement = statements
  }) if length(statements) > 0 }
}

output "cron_plan" {
  value = module.catalog.cron_plan
}

output "external" {
  value = {
    database = var.postgres == null ? keys(local.resources.database) : []
    cache    = var.redis == null ? keys(local.resources.cache) : []
    config   = keys(local.resources.config)
  }
}

output "bindings" {
  value = {
    bucket       = { for k, v in aws_s3_bucket.bucket : k => v.bucket }
    topic        = { for k, v in aws_sns_topic.topic : k => v.arn }
    subscription = { for k, v in aws_sqs_queue.subscription : k => v.url }
    dead_letter  = { for k, v in aws_sqs_queue.dead_letter : k => v.url }
    secret       = { for k, v in aws_secretsmanager_secret.secret : k => v.arn }
    database     = { for k, v in aws_db_instance.database : k => v.endpoint }
    cache        = { for k, v in aws_elasticache_replication_group.cache : k => v.primary_endpoint_address }
  }
}
