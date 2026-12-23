# The boundary's subscription: a new one, or an empty one that a person supplied.
locals {
  created = var.boundary.existing_id == null

  cloud_id = local.created ? one(azurerm_subscription.this[*].subscription_id) : var.boundary.existing_id
  # Azure writes IDs in lower case.
  subscription = "/subscriptions/${lower(local.cloud_id)}"
}

# Destroying this resource cancels the subscription. So a supplied one must never be managed here.
#
# The alias is the resource's name in Azure. With a fixed one, a second try after a lost state meets
# the first subscription and stops, where a random one would buy another.
resource "azurerm_subscription" "this" {
  count = local.created ? 1 : 0

  subscription_name = var.boundary.id
  alias             = var.boundary.id
  billing_scope_id  = var.org.billing_id
  tags              = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

# Every guardrail is attached to the subscription named here. Were it destroyed or replaced, for a
# changed existing_id or a changed place, the guardrails or the policies of the place would be gone
# while the team still works in the subscription. So the plan stops, for a supplied one too.
resource "azurerm_management_group_subscription_association" "this" {
  management_group_id = var.boundary.place_id
  subscription_id     = local.subscription

  lifecycle {
    prevent_destroy = true
  }
}

# A new subscription is not known everywhere at once, nor is its place. Nothing is assigned to it
# before this.
resource "time_sleep" "placed" {
  create_duration = "60s"

  depends_on = [azurerm_management_group_subscription_association.this]
}
