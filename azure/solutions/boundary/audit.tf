# With central, the subscription's activity log also goes to the company's storage account. Azure
# keeps its own copy for 90 days.
#
# It is made here and not by `account`: a new subscription has Microsoft.Insights not registered, and
# this module's root is the one that registers it.
#
# The setting is on the subscription, not in the locked group, so a change of it lifts no lock. The
# deploy role waits for it: the team can deploy nothing that is not logged.
resource "azurerm_monitor_diagnostic_setting" "audit" {
  count = var.guardrails.audit_logs == "central" ? 1 : 0

  name               = "factory-audit"
  target_resource_id = local.subscription
  storage_account_id = var.log_destination

  # Every category the activity log has. It takes no category group.
  dynamic "enabled_log" {
    for_each = ["Administrative", "Security", "ServiceHealth", "Alert", "Recommendation", "Policy", "Autoscale", "ResourceHealth"]
    content {
      category = enabled_log.value
    }
  }
}
