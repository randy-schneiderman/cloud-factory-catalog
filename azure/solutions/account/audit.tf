# With central, the subscription's activity log also goes to the company's storage account. Azure
# keeps its own copy for 90 days.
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

  depends_on = [time_sleep.placed]
}
