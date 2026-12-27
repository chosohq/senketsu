locals {
  object_actions = { read = "s3:GetObject", write = "s3:PutObject", delete = "s3:DeleteObject" }
  statements = { for service, grants in module.catalog.permissions : service => concat(
    [for name, actions in grants.bucket :
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = aws_s3_bucket.bucket[name].arn }
    if contains(actions, "list")],
    [for name, actions in grants.bucket : {
      Effect   = "Allow"
      Action   = sort([for action in actions : local.object_actions[action] if action != "list"])
      Resource = "${aws_s3_bucket.bucket[name].arn}/*"
    } if length(setsubtract(actions, ["list"])) > 0],
    [for name in keys(grants.topic) :
      { Effect = "Allow", Action = ["sns:Publish"], Resource = aws_sns_topic.topic[name].arn }
    ],
    [for name in keys(grants.subscription) :
      { Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility"], Resource = aws_sqs_queue.subscription[name].arn }
    ],
    [for name in keys(grants.secret) :
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_secretsmanager_secret.secret[name].arn }
    ]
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
