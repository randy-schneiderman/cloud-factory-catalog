output "state" {
  description = "Where the team's apps keep their Terraform state."
  value = {
    bucket = google_storage_bucket.state.name
    prefix = "apps/"
  }
}

output "deploy_identity" {
  description = "How the team's pipeline signs in: the service account, and the provider that checks GitHub's token."
  value = {
    deploy_as = google_service_account.deploy.email
    auth      = "oidc"
    provider  = google_iam_workload_identity_pool_provider.github.name
  }
}
