mock_provider "aws" {
  override_during = plan
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-east-1:111122223333:shop-dev-topic-order-created" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::shop-dev-bucket-order-files" }
  }
  mock_resource "aws_secretsmanager_secret" {
    defaults = { arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:shop-dev-secret-mail-token-abcdef" }
  }
}

override_resource {
  target          = aws_sqs_queue.subscription
  override_during = plan
  values          = { arn = "arn:aws:sqs:us-east-1:111122223333:shop-dev-subscription-send-mail" }
}

override_resource {
  target          = aws_sqs_queue.dead_letter
  override_during = plan
  values          = { arn = "arn:aws:sqs:us-east-1:111122223333:shop-dev-dlq-send-mail" }
}

variables {
  catalog_path = "../fixture.json"
  prefix       = "shop-dev"
}

run "private_resources_and_scoped_policies" {
  command = plan

  assert {
    condition = (
      output.bindings.bucket.order_files == "shop-dev-bucket-order-files" &&
      aws_s3_bucket_public_access_block.bucket["order_files"].block_public_acls &&
      aws_s3_bucket_public_access_block.bucket["order_files"].block_public_policy &&
      aws_s3_bucket_public_access_block.bucket["order_files"].ignore_public_acls &&
      aws_s3_bucket_public_access_block.bucket["order_files"].restrict_public_buckets &&
      one(aws_s3_bucket_server_side_encryption_configuration.bucket["order_files"].rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    )
    error_message = "Enforce private, encrypted buckets."
  }

  assert {
    condition = (
      aws_sns_topic_subscription.subscription["send-mail"].endpoint == aws_sqs_queue.subscription["send-mail"].arn &&
      jsondecode(aws_sqs_queue_policy.delivery["send-mail"].policy).Statement[0].Condition.ArnEquals["aws:SourceArn"] == output.bindings.topic["order.created"] &&
      jsondecode(aws_sqs_queue.subscription["send-mail"].redrive_policy).deadLetterTargetArn == aws_sqs_queue.dead_letter["send-mail"].arn &&
      jsondecode(aws_sqs_queue_redrive_allow_policy.dead_letter["send-mail"].redrive_allow_policy).sourceQueueArns[0] == aws_sqs_queue.subscription["send-mail"].arn
    )
    error_message = "Only the source topic should deliver; only the subscribed queue should redrive into its DLQ."
  }

  assert {
    condition = (
      length(jsondecode(output.service_policies.orders).Statement) == 3 &&
      !strcontains(output.service_policies.orders, "secretsmanager") &&
      length(jsondecode(output.service_policies.mail).Statement) == 2 &&
      strcontains(output.service_policies.mail, output.bindings.secret.MAIL_TOKEN) &&
      strcontains(output.service_policies.mail, aws_sqs_queue.subscription["send-mail"].arn) &&
      !contains(keys(output.service_policies), "health")
    )
    error_message = "Do not grant access to resources owned by another service."
  }

  assert {
    condition = (
      length(aws_db_instance.database) == 0 && length(aws_elasticache_replication_group.cache) == 0 &&
      output.external.database[0] == "orders" && output.external.cache[0] == "recent" &&
      output.external.config[0] == "FROM_ADDRESS" && output.cron_plan.cleanup.timezone == "UTC"
    )
    error_message = "Databases and caches require opt-in; config and cron are plans only."
  }
}

run "private_data_opt_in" {
  command = plan
  variables {
    postgres = { private_subnet_group = "db-private", security_group_ids = ["sg-12345678"] }
    redis    = { private_subnet_group = "cache-private", security_group_ids = ["sg-abcdef12"], user_groups = { recent = "orders-users" } }
  }

  assert {
    condition = (
      !aws_db_instance.database["orders"].publicly_accessible && aws_db_instance.database["orders"].storage_encrypted &&
      aws_db_instance.database["orders"].manage_master_user_password && aws_db_instance.database["orders"].deletion_protection &&
      aws_db_instance.database["orders"].db_subnet_group_name == "db-private" &&
      aws_elasticache_replication_group.cache["recent"].subnet_group_name == "cache-private" &&
      aws_elasticache_replication_group.cache["recent"].transit_encryption_mode == "required" &&
      aws_elasticache_replication_group.cache["recent"].at_rest_encryption_enabled &&
      one(aws_elasticache_replication_group.cache["recent"].user_group_ids) == "orders-users"
    )
    error_message = "Opted-in data stores need private networking, authentication and encryption."
  }
}

run "reject_default_subnets" {
  command = plan
  variables {
    postgres = { private_subnet_group = "default", security_group_ids = ["sg-12345678"] }
  }
  expect_failures = [var.postgres]
}

run "reject_cache_without_user_group" {
  command = plan
  variables {
    redis = { private_subnet_group = "cache-private", security_group_ids = ["sg-abcdef12"], user_groups = {} }
  }
  expect_failures = [var.redis]
}
