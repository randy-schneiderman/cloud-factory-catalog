# Storage account names are unique in all of Azure and hold 3 to 24 lower-case letters and digits.
# Six are a hash of the subscription ID, so that the same boundary names elsewhere do not collide.
module "name" {
  source = "../names"

  pattern    = lower(var.context.naming.pattern)
  name       = lower(var.name)
  max_length = 18
  compact    = true
}

locals {
  account_name = "${module.name.value}${substr(sha256(lower(var.context.boundary.cloud_id)), 0, 6)}"

  # Each rule acts on current blobs or on old versions, never on both. A data lake has no versions.
  lifecycle_rules = concat(
    var.archive_after_days == null ? [] : [{
      name = "archive", types = ["blockBlob"], archive = var.archive_after_days, expire = null, old_versions = null
    }],
    var.expire_after_days == null ? [] : [{
      name = "expire", types = ["blockBlob", "appendBlob"], archive = null, expire = var.expire_after_days, old_versions = null
    }],
    var.data_lake ? [] : [{
      name = "old-versions", types = ["blockBlob", "appendBlob"], archive = null, expire = null, old_versions = 30
    }],
  )
}

resource "azurerm_storage_account" "this" {
  name                = local.account_name
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  tags                = var.context.tags

  account_kind = "StorageV2"
  account_tier = "Standard"
  # The archive tier is not offered for zone-redundant accounts.
  account_replication_type = "LRS"
  is_hns_enabled           = var.data_lake

  # Sign-in is Entra ID only, and nothing is readable without it.
  public_network_access = var.public_access ? "Enabled" : "Disabled"

  shared_access_key_enabled        = false
  default_to_oauth_authentication  = true
  local_user_enabled               = false
  allow_nested_items_to_be_public  = false
  cross_tenant_replication_enabled = false
  https_traffic_only_enabled       = true
  min_tls_version                  = "TLS1_2"

  blob_properties {
    versioning_enabled = !var.data_lake

    delete_retention_policy {
      days = 30
    }

    container_delete_retention_policy {
      days = 30
    }
  }
}

resource "azurerm_storage_container" "this" {
  for_each = toset(var.containers)

  name                  = each.value
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = "private"
}

resource "azurerm_storage_management_policy" "this" {
  count = length(local.lifecycle_rules) == 0 ? 0 : 1

  storage_account_id = azurerm_storage_account.this.id

  dynamic "rule" {
    for_each = local.lifecycle_rules

    content {
      name    = rule.value.name
      enabled = true

      filters {
        blob_types   = rule.value.types
        prefix_match = rule.value.name != "archive" || var.archive_containers == null ? null : [for c in var.archive_containers : "${c}/"]
      }

      actions {
        dynamic "base_blob" {
          for_each = rule.value.old_versions == null ? [rule.value] : []

          content {
            tier_to_archive_after_days_since_modification_greater_than = base_blob.value.archive
            delete_after_days_since_modification_greater_than          = base_blob.value.expire
          }
        }

        dynamic "version" {
          for_each = rule.value.old_versions == null ? [] : [rule.value.old_versions]

          content {
            delete_after_days_since_creation = version.value
          }
        }
      }
    }
  }
}
