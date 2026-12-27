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
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "topic", name = "new_order", service = "orders", detail = "" },
      { kind = "topic", name = "NEW-ORDER", service = "mail", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "missing_topic" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "subscription", name = "broken", service = "mail", detail = "unknown" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "unknown_owner" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "bucket", name = "broken", service = "unknown", detail = "" }
    ] })
  }
  expect_failures = [var.catalog]
}

run "name_too_long" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "cache", name = "abcdefghijklmnopqrstuvwxyz0123456789", service = "orders", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "reserved_bucket_suffix" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "bucket", name = "pictures_s3alias", service = "orders", detail = "" }
    ] })
  }
  expect_failures = [output.resources]
}

run "bad_cron_field_count" {
  command = plan
  variables {
    catalog = merge(jsondecode(file("../fixture.json")), { resources = [
      { kind = "cron", name = "cleanup", service = "orders", detail = "@daily" }
    ] })
  }
  expect_failures = [var.catalog]
}
