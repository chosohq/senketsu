variables {
  prefix  = "shop-dev"
  catalog = jsondecode(file("../fixture.json"))
}

run "read_generated_shape" {
  command = plan

  assert {
    condition = (
      output.resources.bucket.order_files.id == "shop-dev-bucket-order-files" &&
      output.resources.secret.MAIL_TOKEN.id == "shop-dev-secret-mail-token" &&
      output.resources.subscription["send-mail"].topic == "order.created" &&
      output.resources.subscription["send-mail"].dead_letter_id == "shop-dev-dlq-send-mail" &&
      output.cron_plan.cleanup.schedule == "0 1 * * *" &&
      output.cron_plan.cleanup.service == "orders" && output.cron_plan.cleanup.timezone == "UTC"
    )
    error_message = "Logical names, ownership, cloud identifiers and UTC schedules must survive catalog decoding."
  }
}

run "reserved_prefix" {
  command = plan
  variables {
    prefix = "goog-test"
  }
  expect_failures = [var.prefix]
}

run "normalization_collision" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "topic", name = "new_order", service = "orders", detail = "" },
      { kind = "topic", name = "NEW-ORDER", service = "mail", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "missing_topic" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "subscription", name = "broken", service = "mail", detail = "unknown" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "unknown_owner" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "bucket", name = "broken", service = "unknown", detail = "" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "name_too_long" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "cache", name = "abcdefghijklmnopqrstuvwxyz0123456789", service = "orders", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "reserved_bucket_suffix" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "bucket", name = "pictures_s3alias", service = "orders", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "bad_cron_field_count" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [], resources = [
      { kind = "cron", name = "cleanup", service = "orders", detail = "@daily" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "reader_not_owner" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [
      { service = "mail", kind = "bucket", name = "order_files", action = "read" }
    ] })
  }
  assert {
    condition     = length(output.permissions.orders.bucket) == 0 && one(output.permissions.mail.bucket.order_files) == "read"
    error_message = "Ownership must not imply grants."
  }
}

run "unknown_resource_use" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [
      { service = "mail", kind = "database", name = "missing", action = "write" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "deny_foreign_secret" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { uses = [
      { service = "orders", kind = "secret", name = "MAIL_TOKEN", action = "read" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "topic_scoped_subscriptions" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), {
      resources = [
        { kind = "topic", name = "orders.created", service = "orders", detail = "" },
        { kind = "topic", name = "orders.paid", service = "orders", detail = "" },
        { kind = "subscription", name = "notify", service = "mail", detail = "orders.created" },
        { kind = "subscription", name = "notify", service = "orders", detail = "orders.paid" }
      ]
      uses = [
        { kind = "subscription", name = "orders.created.notify", service = "mail", action = "consume" },
        { kind = "subscription", name = "orders.paid.notify", service = "orders", action = "consume" }
      ]
    })
  }
  assert {
    condition = (
      output.resources.subscription["orders.created.notify"].id == "shop-dev-subscription-orders-created--notify" &&
      output.resources.subscription["orders.paid.notify"].dead_letter_id == "shop-dev-dlq-orders-paid--notify" &&
      output.resources.subscription["orders.paid.notify"].topic == "orders.paid" &&
      keys(output.permissions.mail.subscription) == ["orders.created.notify"] &&
      keys(output.permissions.orders.subscription) == ["orders.paid.notify"]
    )
    error_message = "Each subscription and its dead letter queue must remain scoped to the correct topic and receiver."
  }
}

run "ambiguous_subscription" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), {
      resources = [
        { kind = "topic", name = "a", service = "orders", detail = "" },
        { kind = "topic", name = "b", service = "orders", detail = "" },
        { kind = "subscription", name = "notify", service = "orders", detail = "a" },
        { kind = "subscription", name = "notify", service = "mail", detail = "b" }
      ]
      uses = [{ kind = "subscription", name = "notify", service = "mail", action = "consume" }]
    })
  }
  expect_failures = [output.permissions]
}
