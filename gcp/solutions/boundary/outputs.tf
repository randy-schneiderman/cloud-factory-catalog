# A failed apply still writes the outputs it can work out. So these hold only when all that they rest
# on has an ID, and when it was all last applied from the module and the inputs of now. A run that
# fails leaves the outputs as they were: missing in a new boundary, or else those of the run before.

locals {
  # The module's own files too, so that no setting can be left out of this by mistake.
  claimed = sha256(jsonencode({
    module = { for file in fileset(path.module, "*.tf") : file => filesha256("${path.module}/${file}") }
    inputs = [var.boundary, var.deploy_subject, var.network, var.state_bucket]
  }))

  made = concat(
    [
      google_iam_deny_policy.deploy.id,
      google_iam_workload_identity_pool_provider.github.id,
      google_project_iam_custom_role.endpoint_user.id,
      google_project_iam_custom_role.model_user.id,
      google_project_iam_member.endpoints.id,
      google_project_iam_member.grants.id,
      google_project_iam_member.storage.id,
      google_service_account_iam_member.trust.id,
      google_storage_bucket.state.id,
      google_storage_bucket_iam_member.state.id,
    ],
    values(google_storage_bucket_iam_binding.state_no_legacy_readers)[*].id,
    values(google_project_iam_member.deploy)[*].id,
    values(google_compute_subnetwork_iam_member.deploy)[*].id,
  )

  complete = terraform_data.applied.output == local.claimed && alltrue([for id in local.made : id != ""])
}

# Built into Terraform, and nothing in the cloud. It takes the new hash only after all of these.
resource "terraform_data" "applied" {
  input = local.claimed

  depends_on = [
    google_compute_subnetwork_iam_member.deploy,
    google_iam_deny_policy.deploy,
    google_iam_workload_identity_pool_provider.github,
    google_project_iam_custom_role.endpoint_user,
    google_project_iam_custom_role.model_user,
    google_project_iam_member.deploy,
    google_project_iam_member.endpoints,
    google_project_iam_member.grants,
    google_project_iam_member.storage,
    google_service_account_iam_member.trust,
    google_storage_bucket.state,
    google_storage_bucket_iam_binding.state_no_legacy_readers,
    google_storage_bucket_iam_member.state,
  ]
}

output "state" {
  description = "Where the team's apps keep their Terraform state."
  value = local.complete ? {
    bucket = google_storage_bucket.state.name
    prefix = "apps/"
  } : null
}

output "deploy_identity" {
  description = "How the team's pipeline signs in: the service account, and the provider that checks GitHub's token."
  value = local.complete ? {
    deploy_as = google_service_account.deploy.email
    auth      = "oidc"
    provider  = google_iam_workload_identity_pool_provider.github.name
  } : null
}
