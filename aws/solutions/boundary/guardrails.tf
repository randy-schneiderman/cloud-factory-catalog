# The account's own settings that match a guardrail. An exception takes a setting off; README.md says
# what that does.
locals {
  # The regions that are on in every account and cannot be switched off. They keep the settings
  # whether they are allowed or not, so that taking one out of allowed_regions opens nothing there.
  default_regions = [
    "ap-northeast-1",
    "ap-northeast-2",
    "ap-northeast-3",
    "ap-south-1",
    "ap-southeast-1",
    "ap-southeast-2",
    "ca-central-1",
    "eu-central-1",
    "eu-north-1",
    "eu-west-1",
    "eu-west-2",
    "eu-west-3",
    "sa-east-1",
    "us-east-1",
    "us-east-2",
    "us-west-1",
    "us-west-2",
  ]
  regions = toset(concat(local.default_regions, var.guardrails.allowed_regions))
}

# All four wait for the policy that keeps the team from loosening them.

# Cuts the account's own VPCs, the default one included, off from internet gateways.
resource "aws_vpc_block_public_access_options" "this" {
  for_each = var.guardrails.public_ip == "denied" ? local.regions : []

  region                      = each.value
  internet_gateway_block_mode = "block-bidirectional"

  depends_on = [aws_iam_policy.boundary]
}

resource "aws_ebs_encryption_by_default" "this" {
  for_each = var.guardrails.encryption_at_rest == "required" ? local.regions : []

  region  = each.value
  enabled = true

  depends_on = [aws_iam_policy.boundary]
}

# Also closes snapshots that are public already.
resource "aws_ebs_snapshot_block_public_access" "this" {
  for_each = var.guardrails.public_storage == "denied" ? local.regions : []

  region = each.value
  state  = "block-all-sharing"

  depends_on = [aws_iam_policy.boundary]
}

# AWS has no mode that also closes images that are public already.
resource "aws_ec2_image_block_public_access" "this" {
  for_each = var.guardrails.public_storage == "denied" ? local.regions : []

  region = each.value
  state  = "block-new-sharing"

  depends_on = [aws_iam_policy.boundary]
}
