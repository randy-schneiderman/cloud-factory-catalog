# After a failed apply, Terraform still writes each output it can work out, depends_on or not. So both
# outputs hold only when everything was last applied in full, from the files and inputs of now. If a
# later run fails, they stay as the last complete run left them.
locals {
  # The module's own files too, so that no setting can be left out of this by mistake.
  claimed = sha256(jsonencode({
    module = { for file in fileset(path.module, "*.tf") : file => filesha256("${path.module}/${file}") }
    inputs = [var.boundary, var.deploy_subject, var.guardrails, var.log_destination, var.state_bucket]
  }))
  complete = terraform_data.applied.output == local.claimed

  state = {
    bucket = var.state_bucket
    prefix = "apps/"
    region = var.boundary.region
  }
  deploy_identity = {
    deploy_as = local.deploy_role
    auth      = "oidc"
  }
}

# Built into Terraform, and nothing in AWS. It takes the new hash only after all of these.
resource "terraform_data" "applied" {
  input = local.claimed

  depends_on = [
    aws_cloudtrail.audit,
    aws_ebs_encryption_by_default.this,
    aws_ebs_snapshot_block_public_access.this,
    aws_ec2_image_block_public_access.this,
    aws_iam_openid_connect_provider.github,
    aws_iam_policy.boundary,
    aws_iam_role.deploy,
    aws_iam_role_policy.deploy,
    aws_iam_role_policy_attachment.deploy,
    aws_s3_bucket.state,
    aws_s3_bucket_lifecycle_configuration.state,
    aws_s3_bucket_policy.state,
    aws_s3_bucket_public_access_block.state,
    aws_s3_bucket_server_side_encryption_configuration.state,
    aws_s3_bucket_versioning.state,
    aws_vpc_block_public_access_options.this,
  ]
}

output "state" {
  description = "Where the team's apps keep their Terraform state."
  value       = local.complete ? local.state : null
}

output "deploy_identity" {
  description = "How the team's pipeline signs in."
  value       = local.complete ? local.deploy_identity : null
}
