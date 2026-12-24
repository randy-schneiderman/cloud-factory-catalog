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
  name           = "acme-orders-dev-docs-blob"
  target_id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/acme-orders-dev-api/providers/Microsoft.Storage/storageAccounts/acmeordersdevdocs"
  subresource    = "blob"
  zone           = "privatelink.blob.core.windows.net"
  subnet_id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"
}

run "zone_given" {
  override_resource {
    target = azurerm_private_endpoint.registered
    values = {
      private_service_connection = {
        private_ip_address = "10.20.0.4"
      }
    }
  }

  variables {
    private_dns_zones = {
      "privatelink.blob.core.windows.net"  = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
      "privatelink.queue.core.windows.net" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.queue.core.windows.net"
    }
  }

  assert {
    condition     = length(azurerm_private_endpoint.registered) == 1 && length(azurerm_private_endpoint.unregistered) == 0
    error_message = "there must be exactly one endpoint, the registered one"
  }

  assert {
    condition     = one(azurerm_private_endpoint.registered[0].private_dns_zone_group[*].private_dns_zone_ids) == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"])
    error_message = "the endpoint must be registered in the zone of its own name"
  }

  assert {
    condition = (azurerm_private_endpoint.registered[0].subnet_id == var.subnet_id
      && azurerm_private_endpoint.registered[0].name == var.name
      && azurerm_private_endpoint.registered[0].resource_group_name == var.resource_group
      && azurerm_private_endpoint.registered[0].location == "eastus"
    && azurerm_private_endpoint.registered[0].tags == tomap({ app = "orders" }))
    error_message = "the endpoint must be in the subnet, the group and the region, with the tags"
  }

  assert {
    condition = (azurerm_private_endpoint.registered[0].private_service_connection[0].private_connection_resource_id == var.target_id
      && azurerm_private_endpoint.registered[0].private_service_connection[0].subresource_names == tolist(["blob"])
    && azurerm_private_endpoint.registered[0].private_service_connection[0].is_manual_connection == false)
    error_message = "the endpoint must connect to the target's subresource without waiting for approval"
  }

  assert {
    condition     = output.private_ip == "10.20.0.4"
    error_message = "private_ip must be the endpoint's address"
  }
}

# Runs after zone_given, on its state: a new zone must not be ignored.
run "zone_changed_later" {
  command = plan

  variables {
    private_dns_zones = {
      "privatelink.blob.core.windows.net"  = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns-new/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
      "privatelink.queue.core.windows.net" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.queue.core.windows.net"
    }
  }

  assert {
    condition     = one(azurerm_private_endpoint.registered[0].private_dns_zone_group[*].private_dns_zone_ids) == tolist(["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns-new/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"])
    error_message = "the endpoint must be registered in the zone of its own name"
  }
}

run "no_zones" {
  override_resource {
    target = azurerm_private_endpoint.unregistered
    values = {
      private_service_connection = {
        private_ip_address = "10.20.0.5"
      }
    }
  }

  assert {
    condition     = length(azurerm_private_endpoint.unregistered) == 1 && length(azurerm_private_endpoint.registered) == 0
    error_message = "there must be exactly one endpoint, the unregistered one"
  }

  assert {
    condition     = length(azurerm_private_endpoint.unregistered[0].private_dns_zone_group) == 0
    error_message = "without a zone, registration is left to the company"
  }

  assert {
    condition = (azurerm_private_endpoint.unregistered[0].subnet_id == var.subnet_id
      && azurerm_private_endpoint.unregistered[0].name == var.name
      && azurerm_private_endpoint.unregistered[0].resource_group_name == var.resource_group
      && azurerm_private_endpoint.unregistered[0].location == "eastus"
    && azurerm_private_endpoint.unregistered[0].tags == tomap({ app = "orders" }))
    error_message = "the endpoint must be in the subnet, the group and the region, with the tags"
  }

  assert {
    condition = (azurerm_private_endpoint.unregistered[0].private_service_connection[0].private_connection_resource_id == var.target_id
      && azurerm_private_endpoint.unregistered[0].private_service_connection[0].subresource_names == tolist(["blob"])
    && azurerm_private_endpoint.unregistered[0].private_service_connection[0].is_manual_connection == false)
    error_message = "the endpoint must connect to the target's subresource without waiting for approval"
  }

  assert {
    condition     = output.private_ip == "10.20.0.5"
    error_message = "private_ip must be the endpoint's address"
  }
}

run "only_other_zones" {
  variables {
    private_dns_zones = {
      "privatelink.queue.core.windows.net" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.queue.core.windows.net"
    }
  }

  assert {
    condition     = length(azurerm_private_endpoint.unregistered) == 1 && length(azurerm_private_endpoint.registered) == 0
    error_message = "there must be exactly one endpoint, the unregistered one"
  }

  assert {
    condition     = length(azurerm_private_endpoint.unregistered[0].private_dns_zone_group) == 0
    error_message = "without a zone, registration is left to the company"
  }
}
