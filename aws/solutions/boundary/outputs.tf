# After a failed apply, Terraform still writes each output it can work out, depends_on or not. The
# deploy role gets its rights last, and both outputs rest on that ID: until a first run has put
# every protection in place, they hand on nothing.
locals {
  ready = aws_iam_role_policy_attachment.deploy.id != null
}

output "state" {
  description = "Where the team's apps keep their Terraform state."
  value = local.ready ? {
    bucket = var.state_bucket
    prefix = "apps/"
    region = var.boundary.region
  } : null
}

output "deploy_identity" {
  description = "How the team's pipeline signs in."
  value = local.ready ? {
    deploy_as = local.deploy_role
    auth      = "oidc"
  } : null
}
