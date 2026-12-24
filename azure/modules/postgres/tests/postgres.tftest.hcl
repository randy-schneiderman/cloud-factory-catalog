mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders", owner = "team-orders" }
  }
  resource_group    = "acme-orders-dev-api"
  name              = "api"
  size              = "small"
  backup_days       = 10
  high_availability = false
  admin             = { name = "acme-orders-dev-api", principal_id = "12121212-1212-1212-1212-121212121212" }
  subnet_id         = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"
}

run "private" {
  assert {
    condition     = azurerm_postgresql_flexible_server.this.public_network_access_enabled == false
    error_message = "the database must have no public access"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server_configuration.tls.name == "require_secure_transport" && azurerm_postgresql_flexible_server_configuration.tls.value == "on" && azurerm_postgresql_flexible_server_configuration.tls.server_id == azurerm_postgresql_flexible_server.this.id
    error_message = "a connection without TLS must be refused"
  }

  assert {
    condition     = output.host == "mockserver.postgres.database.azure.com"
    error_message = "host must be the server's own name, which its certificate is for"
  }
}

run "log" {
  assert {
    condition = ({ for key, setting in azurerm_postgresql_flexible_server_configuration.log : setting.name => setting.value } == { log_min_error_statement = "panic", log_error_verbosity = "terse" }
    && alltrue([for setting in azurerm_postgresql_flexible_server_configuration.log : setting.server_id == azurerm_postgresql_flexible_server.this.id]))
    error_message = "neither a failed statement nor its details may reach the server's log"
  }
}

run "sign_in" {
  assert {
    condition     = azurerm_postgresql_flexible_server.this.authentication[0].password_auth_enabled == false && azurerm_postgresql_flexible_server.this.authentication[0].active_directory_auth_enabled == true && azurerm_postgresql_flexible_server.this.authentication[0].tenant_id == "00000000-0000-0000-0000-000000000000"
    error_message = "sign-in must be with Entra ID of this tenant only"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.administrator_password == null && azurerm_postgresql_flexible_server.this.administrator_password_wo_version == null
    error_message = "there must be no password"
  }

  assert {
    condition = (azurerm_postgresql_flexible_server_active_directory_administrator.app.object_id == "12121212-1212-1212-1212-121212121212"
      && azurerm_postgresql_flexible_server_active_directory_administrator.app.principal_name == "acme-orders-dev-api"
      && azurerm_postgresql_flexible_server_active_directory_administrator.app.principal_type == "ServicePrincipal"
      && azurerm_postgresql_flexible_server_active_directory_administrator.app.tenant_id == "00000000-0000-0000-0000-000000000000"
      && azurerm_postgresql_flexible_server_active_directory_administrator.app.server_name == azurerm_postgresql_flexible_server.this.name
    && azurerm_postgresql_flexible_server_active_directory_administrator.app.resource_group_name == "acme-orders-dev-api")
    error_message = "the app's identity, and nobody else, must be this server's administrator"
  }
}

run "server" {
  # The end is sha256 of the subscription ID: the name is unique in all of Azure.
  assert {
    condition     = azurerm_postgresql_flexible_server.this.name == "acme-orders-dev-api-${substr(sha256("33333333-3333-3333-3333-333333333333"), 0, 6)}"
    error_message = "the server's name must follow the pattern and end with a hash of the subscription, got ${azurerm_postgresql_flexible_server.this.name}"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.location == "eastus" && azurerm_postgresql_flexible_server.this.resource_group_name == "acme-orders-dev-api" && azurerm_postgresql_flexible_server.this.version == "17" && azurerm_postgresql_flexible_server.this.tags == tomap({ app = "orders", owner = "team-orders" })
    error_message = "the server must be in the boundary's region and the group given, with the tags"
  }

  assert {
    condition     = output.database == "postgres"
    error_message = "the database must be the one Azure makes with the server"
  }
}

run "storage" {
  assert {
    condition     = azurerm_postgresql_flexible_server.this.auto_grow_enabled == true && azurerm_postgresql_flexible_server.this.storage_mb == 32768
    error_message = "storage must start at 32 GiB and grow by itself"
  }
}

run "backups" {
  assert {
    condition     = azurerm_postgresql_flexible_server.this.backup_retention_days == 10
    error_message = "backups must be kept for backup_days"
  }

  # The other region may not be in allowed_regions.
  assert {
    condition     = azurerm_postgresql_flexible_server.this.geo_redundant_backup_enabled == false
    error_message = "backups must stay in the boundary's region"
  }
}

# What the endpoint gets is checked in wiring.yaml.
run "endpoint" {
  variables {
    name      = "orders"
    subnet_id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/data"
    private_dns_zones = {
      "privatelink.blob.core.windows.net"       = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
      "privatelink.postgres.database.azure.com" = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.postgres.database.azure.com"
    }
  }

  assert {
    condition     = startswith(azurerm_postgresql_flexible_server.this.name, "acme-orders-dev-orders-")
    error_message = "the server must be named after the use"
  }
}

run "small" {
  command = plan

  assert {
    condition     = azurerm_postgresql_flexible_server.this.sku_name == "B_Standard_B2s" && length(azurerm_postgresql_flexible_server.this.high_availability) == 0
    error_message = "small is B_Standard_B2s, with no standby"
  }
}

run "medium_with_standby" {
  variables {
    size              = "medium"
    high_availability = true
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.sku_name == "GP_Standard_D2ds_v5" && one(azurerm_postgresql_flexible_server.this.high_availability).mode == "ZoneRedundant"
    error_message = "medium is GP_Standard_D2ds_v5, and the standby is in another zone"
  }
}

# Runs on the state of the one before: what is ignored of the standby must not keep it alive.
run "standby_can_be_dropped" {
  command = plan

  variables {
    size = "medium"
  }

  assert {
    condition     = length(azurerm_postgresql_flexible_server.this.high_availability) == 0
    error_message = "high_availability = false must remove the standby"
  }
}

run "large" {
  command = plan

  variables {
    size = "large"
  }

  assert {
    condition     = azurerm_postgresql_flexible_server.this.sku_name == "GP_Standard_D4ds_v5"
    error_message = "large is GP_Standard_D4ds_v5"
  }
}

run "ha" {
  command = plan

  variables {
    high_availability = true
  }

  expect_failures = [var.high_availability]
}

run "long_name" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
      naming   = { pattern = "Acme-Orders-And-Fulfilment-Platform-For-The-Wholesale-Division-{resource}" }
      tags     = {}
    }
  }

  assert {
    condition     = can(regex("^acme-[a-z-]+-[0-9a-f]{6}-[0-9a-f]{6}$", azurerm_postgresql_flexible_server.this.name)) && length(azurerm_postgresql_flexible_server.this.name) <= 63
    error_message = "a server's name has at most 63 lower-case characters, got ${azurerm_postgresql_flexible_server.this.name}"
  }
}

run "refuses_size" {
  command = plan

  variables {
    size = "huge"
  }

  expect_failures = [var.size]
}

run "refuses_short_backups" {
  command = plan

  variables {
    backup_days = 6
  }

  expect_failures = [var.backup_days]
}

run "refuses_part_of_a_day" {
  command = plan

  variables {
    backup_days = 7.5
  }

  expect_failures = [var.backup_days]
}

# PostgreSQL cuts a longer name, and the app could not sign in with it.
run "refuses_long_admin_name" {
  command = plan

  variables {
    admin = { name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", principal_id = "12121212-1212-1212-1212-121212121212" }
  }

  expect_failures = [var.admin]
}

run "refuses_subnet_name" {
  command = plan

  variables {
    subnet_id = "apps"
  }

  expect_failures = [var.subnet_id]
}
