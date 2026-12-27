variable "prefix" {
  type     = string
  nullable = false

  validation {
    condition = (
      can(regex("^[a-z][a-z0-9]*(-[a-z0-9]+)*$", var.prefix)) &&
      !can(regex("^(goog|sthree(-|$)|amzn-s3-demo(-|$))", var.prefix))
    )
    error_message = "Use a lowercase, letter-led deployment prefix with single hyphens, not a reserved goog, sthree or amzn-s3-demo prefix."
  }
}

variable "catalog" {
  type = object({
    app       = string
    services  = list(object({ name = string }))
    resources = list(object({ kind = string, name = string, service = string, detail = string }))
    uses      = optional(list(object({ service = string, kind = string, name = string, action = string })), [])
  })
  nullable = false

  validation {
    condition = (
      trimspace(var.catalog.app) != "" &&
      length(distinct(var.catalog.services[*].name)) == length(var.catalog.services) &&
      alltrue([for s in var.catalog.services : trimspace(s.name) != ""])
    )
    error_message = "Provide an app name and unique, nonempty service names."
  }

  validation {
    condition = alltrue([for r in var.catalog.resources :
      contains(local.kinds, r.kind) && contains(var.catalog.services[*].name, r.service)
    ])
    error_message = "Every resource must have a supported kind and belong to a declared service."
  }

  validation {
    condition = alltrue([for r in var.catalog.resources :
      can(regex("^[a-zA-Z0-9]+([._-][a-zA-Z0-9]+)*$", r.name))
    ])
    error_message = "Use alphanumeric resource names with single separators (. _ -)."
  }

  validation {
    condition = alltrue([for r in var.catalog.resources :
      !strcontains(r.name, ".") && contains([for t in var.catalog.resources : t.name if t.kind == "topic"], r.detail)
      if r.kind == "subscription"
    ])
    error_message = "A subscription name cannot contain a period and its detail must exactly match a declared topic name."
  }

  validation {
    condition     = alltrue([for r in var.catalog.resources : length(regexall("\\S+", r.detail)) == 5 if r.kind == "cron"])
    error_message = "A cron detail must be a five-field UTC schedule."
  }

  validation {
    condition = length(distinct(var.catalog.uses)) == length(var.catalog.uses) && alltrue([
      for edge in var.catalog.uses : contains(var.catalog.services[*].name, edge.service) &&
      contains(lookup(local.actions, edge.kind, []), edge.action) &&
      (edge.kind == "subscription" || anytrue([for r in var.catalog.resources :
        r.kind == edge.kind && r.name == edge.name &&
        (!contains(["secret", "config"], r.kind) || r.service == edge.service)
      ]))
    ])
    error_message = "Declare each use once with a known service, resource and action. Secrets, config and subscriptions require the owner."
  }
}

locals {
  actions = {
    database = ["read", "write"], cache = ["read", "write"], bucket = ["read", "write", "delete", "list"],
    topic    = ["publish"], subscription = ["consume"], secret = ["read"], config = ["read"], cron = ["run"]
  }
  kinds         = keys(local.actions)
  subscriptions = { for r in var.catalog.resources : r.name => r.detail... if r.kind == "subscription" }
  shared        = [for r in var.catalog.resources : r.kind == "subscription" && length(lookup(local.subscriptions, r.name, [])) > 1]
  names         = [for i, r in var.catalog.resources : local.shared[i] ? "${r.detail}.${r.name}" : r.name]
  slugs = [for i, r in var.catalog.resources : replace(lower(
    local.shared[i] ? "${r.detail}--${r.name}" : r.name
  ), "/[._]/", "-")]
  ids = [for i, r in var.catalog.resources : "${var.prefix}-${r.kind}-${local.slugs[i]}"]
}

output "resources" {
  precondition {
    condition     = length(distinct(local.ids)) == length(var.catalog.resources)
    error_message = "Resource names must be unique per kind after lowercasing and separator normalization."
  }

  precondition {
    condition = alltrue([for i, r in var.catalog.resources :
      length(local.ids[i]) <= (r.kind == "cache" ? 40 : 63) &&
      (r.kind != "bucket" || !can(regex("g[0o][0o]gle|-(s3alias|an)$", local.ids[i])))
    ])
    error_message = "The full prefix-kind-name must fit 63 characters (40 for cache); bucket names must not contain google or end in -s3alias or -an."
  }

  value = { for kind in local.kinds : kind => {
    for i, r in var.catalog.resources : local.names[i] => merge(
      { id = local.ids[i], service = r.service },
      kind == "subscription" ? { topic = r.detail, dead_letter_id = "${var.prefix}-dlq-${local.slugs[i]}" } : {}
    ) if r.kind == kind
  } }
}

output "cron_plan" {
  value = { for r in var.catalog.resources : r.name => {
    service  = r.service
    schedule = r.detail
    timezone = "UTC"
  } if r.kind == "cron" }
}

output "services" {
  value = toset(var.catalog.services[*].name)
}

output "permissions" {
  precondition {
    condition = alltrue([for edge in var.catalog.uses :
      anytrue([for i, r in var.catalog.resources :
        r.kind == "subscription" && local.names[i] == edge.name && r.service == edge.service
      ]) if edge.kind == "subscription"
    ])
    error_message = "Only the owning service may consume a subscription. Qualify shared names as topic.subscription."
  }

  value = { for service in var.catalog.services[*].name : service => {
    for kind in local.kinds : kind => {
      for edge in var.catalog.uses : edge.name => edge.action... if edge.kind == kind && edge.service == service
    }
  } }
}
