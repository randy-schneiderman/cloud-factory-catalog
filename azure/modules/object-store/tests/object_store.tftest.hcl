mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
  }
  resource_group = "acme-orders-dev-api"
  name           = "docs"
  containers     = ["landing", "curated"]
}

run "locked_down" {
  assert {
    condition     = azurerm_storage_account.this.name == "acmeordersdevdocs16fea1" && output.name == "acmeordersdevdocs16fea1"
    error_message = "the name must come from the pattern, without hyphens, with a hash of the subscription"
  }

  assert {
    condition     = azurerm_storage_account.this.shared_access_key_enabled == false && azurerm_storage_account.this.local_user_enabled == false
    error_message = "shared keys and local users must be off"
  }

  assert {
    condition     = azurerm_storage_account.this.allow_nested_items_to_be_public == false
    error_message = "nothing may be readable without sign-in"
  }

  assert {
    condition     = azurerm_storage_account.this.min_tls_version == "TLS1_2" && azurerm_storage_account.this.https_traffic_only_enabled == true
    error_message = "only HTTPS with TLS 1.2 or later"
  }

  assert {
    condition     = azurerm_storage_account.this.cross_tenant_replication_enabled == false
    error_message = "data must not be replicated to another tenant"
  }

  assert {
    condition = (azurerm_storage_account.this.blob_properties[0].delete_retention_policy[0].days == 30
    && azurerm_storage_account.this.blob_properties[0].container_delete_retention_policy[0].days == 30)
    error_message = "deleted blobs and containers must be kept for 30 days"
  }

  assert {
    condition     = azurerm_storage_account.this.blob_properties[0].versioning_enabled == true && azurerm_storage_account.this.is_hns_enabled == false
    error_message = "a plain store keeps old versions and has no hierarchical namespace"
  }

  assert {
    condition = (azurerm_storage_account.this.resource_group_name == "acme-orders-dev-api"
      && azurerm_storage_account.this.location == "eastus"
    && azurerm_storage_account.this.tags == tomap({ app = "orders" }))
    error_message = "the account must be in the group and region, with the tags"
  }

  assert {
    condition = (toset(keys(azurerm_storage_container.this)) == toset(["landing", "curated"])
      && alltrue([for name, c in azurerm_storage_container.this : c.name == name && c.container_access_type == "private"
    && c.storage_account_id == azurerm_storage_account.this.id]))
    error_message = "each container must exist and be private"
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].storage_account_id == azurerm_storage_account.this.id
      && [for r in azurerm_storage_management_policy.this[0].rule : r.name] == ["old-versions"]
    && azurerm_storage_management_policy.this[0].rule[0].enabled)
    error_message = "unless asked for, the only rule on this account is the one for old versions"
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].rule[0].actions[0].version[0].delete_after_days_since_creation == 30
    && length(azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob) == 0)
    error_message = "old versions go after 30 days, and no current blob is touched"
  }

  assert {
    condition     = output.id == azurerm_storage_account.this.id && output.blob_endpoint == azurerm_storage_account.this.primary_blob_endpoint
    error_message = "the outputs must be the account's"
  }
}

run "another_subscription" {
  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "44444444-4444-4444-4444-444444444444", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = azurerm_storage_account.this.name == "acmeordersdevdocsfc1bf1"
    error_message = "the same names in another subscription must give another account name"
  }
}

# Azure treats the ID the same in any case, so the account must not be renamed by it.
run "subscription_id_in_capitals" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "ABCDEF00-AAAA-BBBB-CCCC-DDDDEEEEFFFF", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = azurerm_storage_account.this.name == "acmeordersdevdocs0e51d8"
    error_message = "the hash must not depend on the case of the subscription ID"
  }
}

run "data_lake" {
  variables {
    data_lake = true
  }

  assert {
    condition     = azurerm_storage_account.this.is_hns_enabled == true && azurerm_storage_account.this.blob_properties[0].versioning_enabled == false
    error_message = "a data lake has a hierarchical namespace, which allows no versioning"
  }

  assert {
    condition = (azurerm_storage_account.this.blob_properties[0].delete_retention_policy[0].days == 30
    && azurerm_storage_account.this.blob_properties[0].container_delete_retention_policy[0].days == 30)
    error_message = "a data lake keeps deleted data for 30 days too"
  }

  # Archive storage is not offered for zone-redundant accounts.
  assert {
    condition     = azurerm_storage_account.this.account_replication_type == "LRS"
    error_message = "the replication type must allow the archive tier"
  }

  assert {
    condition     = length(azurerm_storage_management_policy.this) == 0
    error_message = "a data lake has no old versions, so nothing to manage unless asked"
  }
}

run "archive_only" {
  variables {
    data_lake          = true
    archive_after_days = 90
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].storage_account_id == azurerm_storage_account.this.id
      && [for r in azurerm_storage_management_policy.this[0].rule : r.name] == ["archive"]
    && azurerm_storage_management_policy.this[0].rule[0].enabled)
    error_message = "one rule, on this account, for archiving"
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob[0].tier_to_archive_after_days_since_modification_greater_than == 90
      && azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob[0].delete_after_days_since_modification_greater_than == null
    && length(azurerm_storage_management_policy.this[0].rule[0].actions[0].version) == 0)
    error_message = "current blobs are archived after the given days, and nothing is deleted"
  }
}

run "expire_only" {
  variables {
    expire_after_days = 400
  }

  assert {
    condition     = [for r in azurerm_storage_management_policy.this[0].rule : r.name] == ["expire", "old-versions"]
    error_message = "a rule for current blobs and one for old versions"
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].rule[0].enabled
      && azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob[0].delete_after_days_since_modification_greater_than == 400
      && azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob[0].tier_to_archive_after_days_since_modification_greater_than == null
    && length(azurerm_storage_management_policy.this[0].rule[0].actions[0].version) == 0)
    error_message = "current blobs are deleted after the given days, and only that"
  }

  assert {
    condition     = azurerm_storage_management_policy.this[0].rule[1].actions[0].version[0].delete_after_days_since_creation == 30
    error_message = "old versions still go after 30 days"
  }
}

run "archive_and_expire" {
  variables {
    archive_after_days = 90
    expire_after_days  = 91
  }

  assert {
    condition     = [for r in azurerm_storage_management_policy.this[0].rule : r.name] == ["archive", "expire", "old-versions"]
    error_message = "one rule for each thing"
  }

  assert {
    condition     = azurerm_storage_management_policy.this[0].rule[0].filters[0].blob_types == toset(["blockBlob"])
    error_message = "only block blobs can be archived"
  }
  assert {
    condition     = azurerm_storage_management_policy.this[0].rule[1].filters[0].blob_types == toset(["blockBlob", "appendBlob"])
    error_message = "expiry must reach block and append blobs"
  }
  assert {
    condition     = azurerm_storage_management_policy.this[0].rule[2].filters[0].blob_types == toset(["blockBlob", "appendBlob"])
    error_message = "old versions of block and append blobs must go"
  }

  assert {
    condition = (azurerm_storage_management_policy.this[0].rule[0].actions[0].base_blob[0].tier_to_archive_after_days_since_modification_greater_than == 90
    && azurerm_storage_management_policy.this[0].rule[1].actions[0].base_blob[0].delete_after_days_since_modification_greater_than == 91)
    error_message = "archive after 90 days and delete after 91"
  }
}

run "archive_needs_whole_days" {
  command = plan

  variables {
    archive_after_days = 0
  }

  expect_failures = [var.archive_after_days]
}

run "expiry_needs_whole_days" {
  command = plan

  variables {
    expire_after_days = 1.5
  }

  expect_failures = [var.expire_after_days]
}

run "expiry_not_after_archive" {
  command = plan

  variables {
    archive_after_days = 90
    expire_after_days  = 90
  }

  expect_failures = [var.expire_after_days]
}

run "reachable_from_outside_by_default" {
  assert {
    condition     = azurerm_storage_account.this.public_network_access == "Enabled"
    error_message = "teams and pipelines load data from outside unless the caller says otherwise"
  }
}

run "closed_to_the_public" {
  variables {
    public_access = false
  }

  assert {
    condition     = azurerm_storage_account.this.public_network_access == "Disabled"
    error_message = "the account must have no public access"
  }
}

run "archive_some_containers" {
  variables {
    data_lake          = true
    archive_after_days = 90
    archive_containers = ["landing"]
  }

  assert {
    condition     = tolist(azurerm_storage_management_policy.this[0].rule[0].filters[0].prefix_match) == tolist(["landing/"])
    error_message = "only the blobs of the named container are archived"
  }
}

run "no_container_to_archive" {
  command = plan

  variables {
    archive_containers = []
  }

  expect_failures = [var.archive_containers]
}
