locals {
  # An app's name may hold neither capitals nor two hyphens in a row.
  pattern = lower(var.context.naming.pattern)
  name    = replace(lower(var.name), "/-+/", "-")

  sizes = {
    small  = { cpu = 0.5, memory = "1Gi" }
    medium = { cpu = 1, memory = "2Gi" }
    large  = { cpu = 2, memory = "4Gi" }
  }
}

module "app_name" {
  source = "../names"

  pattern    = local.pattern
  name       = local.name
  max_length = 32
}

module "environment_name" {
  source = "../names"

  pattern    = local.pattern
  name       = local.name
  max_length = 60
}

# The underscore keeps it apart from the groups of other items, whose names cannot hold one.
module "managed_group_name" {
  source = "../names"

  pattern    = var.context.naming.pattern
  name       = "${var.name}_managed"
  max_length = 90
}

resource "azurerm_container_app_environment" "this" {
  name                = module.environment_name.value
  resource_group_name = var.resource_group
  location            = var.context.boundary.region
  # Azure copies these to the group it makes below. The account's policy refuses a group without them.
  tags                               = var.context.tags
  infrastructure_resource_group_name = module.managed_group_name.value

  infrastructure_subnet_id = var.app_subnet_id

  # No public way in, whatever the public_ip guardrail says.
  internal_load_balancer_enabled = true
  public_network_access          = "Disabled"

  # A delegated subnet needs an environment with workload profiles. This one is paid for by use.
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  # The other choice, a Log Analytics workspace given here, would need the workspace's shared key.
  logs_destination = "azure-monitor"
}

resource "azurerm_container_app" "this" {
  name                         = module.app_name.value
  resource_group_name          = var.resource_group
  container_app_environment_id = azurerm_container_app_environment.this.id
  tags                         = var.context.tags
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"

  identity {
    type         = "UserAssigned"
    identity_ids = [var.identity_id]
  }

  # Without a password: the identity needs the role AcrPull on the registry.
  dynamic "registry" {
    for_each = var.registry_server == null ? [] : [var.registry_server]
    content {
      server   = registry.value
      identity = var.identity_id
    }
  }

  ingress {
    # "External" means from outside the environment, not from the internet. The environment is
    # internal, so its only address is a private one in the company's network. With false, only other
    # apps in this environment could call the app, and there are none.
    external_enabled = true
    # Plain HTTP is redirected to HTTPS.
    allow_insecure_connections = false
    target_port                = var.port

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0
    max_replicas = 10

    container {
      name   = "app"
      image  = var.image
      cpu    = local.sizes[var.size].cpu
      memory = local.sizes[var.size].memory

      dynamic "env" {
        for_each = var.variables
        content {
          name  = env.key
          value = env.value
        }
      }

      # Four minutes to start.
      startup_probe {
        transport               = "HTTP"
        path                    = var.health_path
        port                    = var.port
        interval_seconds        = 10
        timeout                 = 5
        failure_count_threshold = 24
      }

      readiness_probe {
        transport               = "HTTP"
        path                    = var.health_path
        port                    = var.port
        interval_seconds        = 10
        timeout                 = 5
        failure_count_threshold = 3
        success_count_threshold = 1
      }

      liveness_probe {
        transport               = "HTTP"
        path                    = var.health_path
        port                    = var.port
        interval_seconds        = 30
        timeout                 = 5
        failure_count_threshold = 3
      }
    }
  }
}

# Azure makes up the environment's domain and keeps it unique. So this zone cannot clash with one of
# the company's or of another use.
resource "azurerm_private_dns_zone" "this" {
  name                = azurerm_container_app_environment.this.default_domain
  resource_group_name = var.resource_group
  tags                = var.context.tags
}

resource "azurerm_private_dns_a_record" "apps" {
  name                = "*"
  private_dns_zone_id = azurerm_private_dns_zone.this.id
  ttl                 = 300
  records             = [azurerm_container_app_environment.this.static_ip_address]
  tags                = var.context.tags
}

# The link belongs to the zone and changes nothing in the network itself.
resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  name                 = module.environment_name.value
  private_dns_zone_id  = azurerm_private_dns_zone.this.id
  virtual_network_id   = var.network_id
  registration_enabled = false
  tags                 = var.context.tags
}
