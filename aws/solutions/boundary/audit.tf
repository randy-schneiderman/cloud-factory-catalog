# The account's audit trail. `account` protects the name by a service control policy. The bucket is
# the company's, and so is its policy, which must let CloudTrail write from this account.
locals {
  trail_name = "factory-audit"

  # arn:aws:s3:::<bucket>, or arn:aws:s3:::<bucket>/<prefix>
  log_path   = var.log_destination == null ? [""] : split("/", trimprefix(var.log_destination, "arn:aws:s3:::"))
  log_prefix = join("/", slice(local.log_path, 1, length(local.log_path)))
}

resource "aws_cloudtrail" "audit" {
  count = var.log_destination == null ? 0 : 1

  name                          = local.trail_name
  s3_bucket_name                = local.log_path[0]
  s3_key_prefix                 = local.log_prefix == "" ? null : local.log_prefix
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  enable_logging                = true
}
