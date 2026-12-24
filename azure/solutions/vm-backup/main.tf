locals {
  # The validation of subnet makes sure that it exists.
  subnets   = { for id in var.context.network.subnets : split("/", id)[10] => id }
  subnet_id = var.subnet == null ? var.context.network.subnets[0] : local.subnets[var.subnet]

  # None has a temporary disk: Azure refuses a resize between sizes with one and without.
  sizes = {
    small  = "Standard_B2als_v2"
    medium = "Standard_D2s_v5"
    large  = "Standard_D4s_v5"
  }

  # Azure Backup keeps its restore points in a group of its own, named <prefix><number>. A name in a
  # use has no underscore, so this is no other use's group.
  restore_prefix = "${module.group_name.value}_rp"
}

module "group_name" {
  source = "../../modules/names"

  pattern = var.context.naming.pattern
  name    = var.name
  # Room for "_rp1".
  max_length = 80
}

# The machine, its interface, security group, identity and backup policy.
module "resource_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 63
}

module "vault_name" {
  source = "../../modules/names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 50
}

resource "azurerm_resource_group" "this" {
  name     = module.group_name.value
  location = var.context.boundary.region
  tags     = var.context.tags
}

# Made before Azure Backup makes it: its own would have no tags, which the account's policy refuses.
resource "azurerm_resource_group" "restore" {
  name     = "${local.restore_prefix}1"
  location = var.context.boundary.region
  tags     = var.context.tags
}

# The machine's own identity, with no rights.
module "identity" {
  source = "../../modules/workload-identity"

  context        = var.context
  resource_group = azurerm_resource_group.this.name
  name           = module.resource_name.value
  grants         = {}
}

resource "azurerm_network_security_group" "this" {
  name                = module.resource_name.value
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  tags                = var.context.tags
}

# A rule of its own, not a block in the group, so that rules the company adds stay. 100 is the first
# priority there is. Azure's default rules still let the company network in.
resource "azurerm_network_security_rule" "no_internet" {
  name                        = "deny-internet-inbound"
  resource_group_name         = azurerm_resource_group.this.name
  network_security_group_name = azurerm_network_security_group.this.name
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_address_prefix       = "Internet"
  source_port_range           = "*"
  destination_address_prefix  = "*"
  destination_port_range      = "*"
}

# No public_ip_address_id: no public address.
resource "azurerm_network_interface" "this" {
  name                = module.resource_name.value
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  tags                = var.context.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = local.subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_network_interface_security_group_association" "this" {
  network_interface_id      = azurerm_network_interface.this.id
  network_security_group_id = azurerm_network_security_group.this.id
}

# No encryption_at_host_enabled: it needs a feature registered in each subscription.
resource "azurerm_linux_virtual_machine" "this" {
  name                  = module.resource_name.value
  computer_name         = var.name
  resource_group_name   = azurerm_resource_group.this.name
  location              = var.context.boundary.region
  tags                  = var.context.tags
  size                  = local.sizes[var.size]
  network_interface_ids = [azurerm_network_interface.this.id]

  admin_username                  = "azureuser"
  disable_password_authentication = true

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.ssh_public_key
  }

  # Trusted launch.
  secure_boot_enabled = true
  vtpm_enabled        = true

  os_disk {
    name                 = module.resource_name.value
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = var.disk_gb
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server" # Gen2, which trusted launch needs
    version   = "latest"
  }

  # cloud-init runs it once, when the machine is first made.
  custom_data = var.cloud_init == null ? null : base64encode(var.cloud_init)

  identity {
    type         = "UserAssigned"
    identity_ids = [module.identity.id]
  }

  # Azure's own storage, for the serial console's log.
  boot_diagnostics {}

  # The backup extension needs it.
  allow_extension_operations = true

  lifecycle {
    # A new name, key or region would replace the machine, and lose what its disk holds.
    prevent_destroy = true
    # A change to custom data would replace the machine. The image's version is picked once. Company
    # policy may add an identity of its own, which must stay.
    ignore_changes = [custom_data, source_image_reference[0].version, identity]

    precondition {
      condition     = var.disk_gb >= 30
      error_message = "disk_gb must be at least 30 on azure: that is the size of the image's disk."
    }
  }

  # The backup policy, and so the vault: the account's policy refuses to delete a machine, and a run that
  # stops there must not have gone for the vault. Only the protection is removed before the machine.
  depends_on = [
    azurerm_network_interface_security_group_association.this,
    azurerm_network_security_rule.no_internet,
    azurerm_backup_policy_vm.this,
  ]
}

resource "azurerm_recovery_services_vault" "this" {
  name                = module.vault_name.value
  resource_group_name = azurerm_resource_group.this.name
  location            = var.context.boundary.region
  tags                = var.context.tags
  sku                 = "Standard"

  # Azure refuses to delete a backup before it expires, so a removal stops at the protected machine,
  # before backups stop. Unlocked: the platform team can still turn it off to remove the item.
  immutability = "Unlocked"
  # The default copies backups to the paired region, which the company may not allow.
  storage_mode_type             = "ZoneRedundant"
  public_network_access_enabled = false

  # Failed jobs raise Azure Monitor alerts. Azure has retired the classic alerts, which the provider
  # would otherwise turn on with this block.
  monitoring {
    alerts_for_all_job_failures_enabled            = true
    alerts_for_critical_operation_failures_enabled = false
    email_notifications_for_site_recovery_enabled  = false
  }

  # For a restore to a staging storage account, which the platform team grants by hand.
  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_backup_policy_vm" "this" {
  name                = module.resource_name.value
  resource_group_name = azurerm_resource_group.this.name
  recovery_vault_name = azurerm_recovery_services_vault.this.name
  # Enhanced, which a trusted launch machine needs.
  policy_type                    = "V2"
  timezone                       = "UTC"
  instant_restore_retention_days = var.snapshot_days

  backup {
    frequency = "Daily"
    time      = "23:00"
  }

  retention_daily {
    count = var.backup_days
  }

  instant_restore_resource_group {
    prefix = local.restore_prefix
  }

  depends_on = [azurerm_resource_group.restore]
}

# Everything else here is a dependency of this one. So when the immutable vault refuses its removal,
# nothing is removed and backups go on.
resource "azurerm_backup_protected_vm" "this" {
  resource_group_name = azurerm_resource_group.this.name
  recovery_vault_name = azurerm_recovery_services_vault.this.name
  source_vm_id        = azurerm_linux_virtual_machine.this.id
  backup_policy_id    = azurerm_backup_policy_vm.this.id
  # A run turns backups on again if someone stopped or suspended them.
  protection_state = "Protected"
}
