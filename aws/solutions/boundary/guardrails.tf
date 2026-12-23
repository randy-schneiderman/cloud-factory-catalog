# The account's own settings that match a guardrail, in every allowed region. The service control
# policy of `account` closes all other regions. An exception takes a setting off; README.md says what
# that does.
locals {
  regions = toset(var.guardrails.allowed_regions)
}

# Cuts the account's own VPCs, the default one included, off from internet gateways.
resource "aws_vpc_block_public_access_options" "this" {
  for_each = var.guardrails.public_ip == "denied" ? local.regions : []

  region                      = each.value
  internet_gateway_block_mode = "block-bidirectional"
}

resource "aws_ebs_encryption_by_default" "this" {
  for_each = var.guardrails.encryption_at_rest == "required" ? local.regions : []

  region  = each.value
  enabled = true
}

# Also closes snapshots that are public already.
resource "aws_ebs_snapshot_block_public_access" "this" {
  for_each = var.guardrails.public_storage == "denied" ? local.regions : []

  region = each.value
  state  = "block-all-sharing"
}

# AWS has no mode that also closes images that are public already.
resource "aws_ec2_image_block_public_access" "this" {
  for_each = var.guardrails.public_storage == "denied" ? local.regions : []

  region = each.value
  state  = "block-new-sharing"
}
