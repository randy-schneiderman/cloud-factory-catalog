# A failed apply still writes the outputs it can work out. These need the ID of every policy, of
# the audit logs' grant and of the default service accounts' clean-up, so a run that failed at one
# hands on neither the project nor a claim that its guardrails hold.
locals {
  guarded = alltrue([for id in concat(
    values(google_org_policy_policy.guardrail)[*].id,
    google_storage_bucket_iam_member.audit_writer[*].id,
    [google_project_default_service_accounts.this.id],
  ) : id != ""])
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
