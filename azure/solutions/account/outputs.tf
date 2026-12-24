# A failed apply still writes the outputs it can work out. So these hold only when the subscription is
# placed, every policy is assigned and the audit logs are sent, all with the values of now. A run that
# fails before that leaves the outputs as they were: empty for a new subscription, or else the claims
# of the run before.

locals {
  claimed = sha256(jsonencode({
    policies         = local.policies
    own_rule         = local.own_rule
    keep_rule        = local.keep_rule
    keep_inside_rule = local.keep_inside_rule
    log_destination  = var.guardrails.audit_logs == "central" ? var.log_destination : null
  }))

  guarded = terraform_data.applied.output == local.claimed && alltrue([for id in concat(
    [azurerm_management_group_subscription_association.this.id],
    values(azurerm_subscription_policy_assignment.guardrail)[*].id,
    [azurerm_subscription_policy_assignment.own.id],
    [azurerm_subscription_policy_assignment.keep.id, azurerm_subscription_policy_assignment.keep_inside.id],
    azurerm_monitor_diagnostic_setting.audit[*].id,
  ) : id != ""])
}

# Built into Terraform, and nothing in the cloud. It takes the new hash only after all of these.
resource "terraform_data" "applied" {
  input = local.claimed

  depends_on = [
    azurerm_management_group_subscription_association.this,
    azurerm_subscription_policy_assignment.guardrail,
    azurerm_policy_definition.own,
    azurerm_subscription_policy_assignment.own,
    azurerm_policy_definition.keep,
    azurerm_subscription_policy_assignment.keep,
    azurerm_policy_definition.keep_inside,
    azurerm_subscription_policy_assignment.keep_inside,
    azurerm_monitor_diagnostic_setting.audit,
  ]
}

output "cloud_id" {
  description = "The subscription ID. For a supplied subscription, the same as existing_id."
  value       = local.guarded ? local.cloud_id : null
}

output "admin_role" {
  description = "Always null: azure needs no role to fill the subscription."
  value       = null
}

output "enforced_by" {
  description = "For each guardrail, cloud if Azure enforces its value, or else pipeline."
  value = local.guarded ? {
    allowed_regions    = "cloud"
    public_ip          = var.guardrails.public_ip == "denied" ? "cloud" : "pipeline"
    public_storage     = "pipeline" # a static website can be switched on where Azure Policy does not see it
    identity_keys      = var.guardrails.identity_keys == "denied" ? "cloud" : "pipeline"
    encryption_at_rest = var.guardrails.encryption_at_rest == "required" ? "cloud" : "pipeline"
    audit_logs         = var.guardrails.audit_logs == "central" ? "cloud" : "pipeline"
    required_tags      = "pipeline"
  } : null
}
