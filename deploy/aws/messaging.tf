resource "aws_sns_topic" "topic" {
  for_each             = local.resources.topic
  name                 = each.value.id
  kms_master_key_id    = "alias/aws/sns"
  maximum_message_size = 349528
}

resource "aws_sqs_queue" "dead_letter" {
  for_each                  = local.resources.subscription
  name                      = each.value.dead_letter_id
  sqs_managed_sse_enabled   = true
  max_message_size          = 349528
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "subscription" {
  for_each                = local.resources.subscription
  name                    = each.value.id
  sqs_managed_sse_enabled = true
  max_message_size        = 349528
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter[each.key].arn
    maxReceiveCount     = 5
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dead_letter" {
  for_each  = aws_sqs_queue.dead_letter
  queue_url = each.value.url
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.subscription[each.key].arn]
  })
}

resource "aws_sqs_queue_policy" "delivery" {
  for_each  = local.resources.subscription
  queue_url = aws_sqs_queue.subscription[each.key].url
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "sns.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.subscription[each.key].arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_sns_topic.topic[each.value.topic].arn } }
    }]
  })
}

resource "aws_sns_topic_subscription" "subscription" {
  for_each             = local.resources.subscription
  topic_arn            = aws_sns_topic.topic[each.value.topic].arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.subscription[each.key].arn
  raw_message_delivery = true
  depends_on           = [aws_sqs_queue_policy.delivery]
}
