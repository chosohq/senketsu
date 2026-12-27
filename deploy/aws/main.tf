variable "catalog_path" {
  type = string
}

variable "prefix" {
  type = string
}

module "catalog" {
  source  = "../catalog"
  catalog = jsondecode(file(var.catalog_path))
  prefix  = var.prefix
}

locals {
  resources = module.catalog.resources
}

resource "aws_s3_bucket" "bucket" {
  for_each      = local.resources.bucket
  bucket        = each.value.id
  force_destroy = false
}

resource "aws_s3_bucket_ownership_controls" "bucket" {
  for_each = aws_s3_bucket.bucket
  bucket   = each.value.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "bucket" {
  for_each                = aws_s3_bucket.bucket
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "bucket" {
  for_each = aws_s3_bucket.bucket
  bucket   = each.value.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_secretsmanager_secret" "secret" {
  for_each = local.resources.secret
  name     = each.value.id
}
