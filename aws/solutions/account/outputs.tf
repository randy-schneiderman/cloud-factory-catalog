# After a failed apply, Terraform still writes each output it can work out. An output built from the
# settings alone would then claim guardrails that AWS never got. So all three rest on
# terraform_data.guarded, which is written last:
# - Until a first run has attached every policy it does not exist, and no output is handed on.
# - If a later run fails to change a policy, the outputs keep their old values. Where Terraform works
#   them out anyway, the hash in it differs from the hash of today's policies, and enforced_by says
#   pipeline for everything.
locals {
  guarded_by = sha256(jsonencode([
    local.guardrails_document,
    local.denied.public_storage ? local.public_storage_document : "",
  ]))
  guarded = terraform_data.guarded.output == local.guarded_by

  # Which guardrails AWS enforces once the policies are in place. README.md lists what each one does
  # not cover. Nothing in AWS requires the tags.
  enforced = {
    allowed_regions    = true
    public_ip          = local.denied.public_ip
    public_storage     = local.denied.public_storage
    identity_keys      = local.denied.identity_keys
    encryption_at_rest = var.guardrails.encryption_at_rest == "required"
    audit_logs         = var.guardrails.audit_logs == "central"
    required_tags      = false
  }
}

output "cloud_id" {
  description = "ID of the account."
  value       = terraform_data.guarded.output == null ? null : aws_organizations_account.this.id
}

output "admin_role" {
  description = "ARN of the role the factory assumes to fill the account."
  value       = terraform_data.guarded.output == null ? null : local.admin_role
}

output "enforced_by" {
  description = "Who enforces each guardrail: cloud or pipeline."
  value       = { for name, by_aws in local.enforced : name => by_aws && local.guarded ? "cloud" : "pipeline" }
}
