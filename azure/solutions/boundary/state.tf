# The factory's own group: the team's state and the identity its pipeline runs as.
locals {
  # Azure writes IDs in lower case.
  subscription = "/subscriptions/${lower(var.boundary.cloud_id)}"
}

# Under the lock, a change of tags would make every later run fail. So what the company's own policies
# add to them, or a changed tag, is left alone here and on what is in the group.
resource "azurerm_resource_group" "factory" {
  name     = "factory-${var.boundary.id}"
  location = var.boundary.region
  tags     = var.tags

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [tags]
  }
}

# Every version of the state stays: nothing here deletes old ones, and a deleted container can be
# restored for 30 days. Versions are what protects the state: the deploy identity can turn off soft delete
# of blobs through the storage endpoint, which no lock covers.
resource "azurerm_storage_account" "state" {
  name                = var.state_bucket
  resource_group_name = azurerm_resource_group.factory.name
  location            = var.boundary.region
  tags                = var.tags

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  # The pipeline and the factory reach it from GitHub's machines.
  public_network_access_enabled = true

  # Sign-in is Entra ID only, and nothing is readable without it.
  shared_access_key_enabled        = false
  default_to_oauth_authentication  = true
  local_user_enabled               = false
  sftp_enabled                     = false
  allow_nested_items_to_be_public  = false
  cross_tenant_replication_enabled = false
  https_traffic_only_enabled       = true
  min_tls_version                  = "TLS1_2"

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days                     = 30
      permanent_delete_enabled = false
    }

    container_delete_retention_policy {
      days = 30
    }
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [tags]
  }
}

resource "azurerm_storage_container" "state" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.state.id
  container_access_type = "private"

  lifecycle {
    prevent_destroy = true
  }
}
