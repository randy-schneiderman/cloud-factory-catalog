# A failed apply still writes the outputs it can work out. So these hold only when every policy, the
# audit logs' grant and the default service accounts' clean-up have an ID, and when all of them were
# last applied with the values of now. A run that fails at one leaves the outputs as they were: empty
# in a new project, or else the claims of the run before.

locals {
  claimed = sha256(jsonencode({ policies = local.policies, default_grants = local.default_grants, audit_bucket = local.audit_bucket }))

  guarded = terraform_data.applied.output == local.claimed && alltrue([for id in concat(
    values(google_org_policy_policy.guardrail)[*].id,
    [google_org_policy_policy.default_grants.id],
    google_storage_bucket_iam_member.audit_writer[*].id,
    [google_project_default_service_accounts.this.id],
  ) : id != ""])
}

# Built into Terraform, and nothing in the cloud. It takes the new hash only after all of these.
resource "terraform_data" "applied" {
  input = local.claimed

  depends_on = [
    google_org_policy_policy.guardrail,
    google_org_policy_policy.default_grants,
    google_logging_project_sink.audit,
    google_storage_bucket_iam_member.audit_writer,
    google_project_default_service_accounts.this,
  ]
}

output "cloud_id" {
  description = "The project ID."
  value       = local.guarded ? google_project.this.project_id : null
}

output "admin_role" {
  description = "Always null: gcp needs no role to fill the project."
  value       = null
}

output "enforced_by" {
  description = "For each guardrail, cloud if Google Cloud enforces its value, or else pipeline."
  value = local.guarded ? {
    allowed_regions    = "cloud"
    public_ip          = var.guardrails.public_ip == "denied" ? "cloud" : "pipeline"
    public_storage     = var.guardrails.public_storage == "denied" ? "cloud" : "pipeline"
    identity_keys      = var.guardrails.identity_keys == "denied" ? "cloud" : "pipeline"
    encryption_at_rest = var.guardrails.encryption_at_rest == "required" ? "cloud" : "pipeline"
    audit_logs         = var.guardrails.audit_logs == "central" ? "cloud" : "pipeline"
    required_tags      = "pipeline"
  } : null
}
