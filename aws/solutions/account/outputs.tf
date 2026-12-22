# A failed apply still writes the outputs it can work out. These need the ID of every attachment, so a
# run that failed to attach a policy hands on neither the account nor a claim that it is guarded.
locals {
  guarded = alltrue([
    for attachment in concat(
      [aws_organizations_policy_attachment.guardrails],
      aws_organizations_policy_attachment.public_storage,
    ) : attachment.id != ""
  ])
}

output "cloud_id" {
  description = "ID of the account."
  value       = local.guarded ? aws_organizations_account.this.id : null
}

output "admin_role" {
  description = "ARN of the role the factory assumes to fill the account."
  value       = local.guarded ? local.admin_role : null
}

# cloud only where AWS refuses a violation. README.md lists what each guardrail does not cover.
output "enforced_by" {
  description = "Who enforces each guardrail: cloud or pipeline."
  value = local.guarded ? {
    allowed_regions    = "cloud"
    public_ip          = local.denied.public_ip ? "cloud" : "pipeline"
    public_storage     = local.denied.public_storage ? "cloud" : "pipeline"
    identity_keys      = local.denied.identity_keys ? "cloud" : "pipeline"
    encryption_at_rest = var.guardrails.encryption_at_rest == "required" ? "cloud" : "pipeline"
    audit_logs         = var.guardrails.audit_logs == "central" ? "cloud" : "pipeline"
    required_tags      = "pipeline"
  } : null
}
