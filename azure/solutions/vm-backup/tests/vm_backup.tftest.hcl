mock_provider "azurerm" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = { cloud = "azure", id = "acme-orders-dev", cloud_id = "33333333-3333-3333-3333-333333333333", app = "orders", env = "dev", region = "eastus" }
    naming   = { pattern = "acme-orders-dev-{resource}" }
    tags     = { app = "orders" }
    network = {
      id = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
      subnets = [
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps",
        "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/data",
      ]
    }
    guardrails = { public_ip = { value = "denied", enforced_by = "cloud" } }
  }
  ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGFjbWUtZXhhbXBsZS1rZXktbm90LWZvci11c2UhISEh acme-example"
}

run "private" {
  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "the machine's identity is given no role"
  }

  assert {
    condition     = length(azurerm_network_interface.this.ip_configuration) == 1 && azurerm_network_interface.this.ip_configuration[0].public_ip_address_id == null
    error_message = "the machine must have no public address"
  }

  assert {
    condition     = azurerm_network_interface.this.ip_configuration[0].subnet_id == var.context.network.subnets[0]
    error_message = "by default the machine's address is in the network's first subnet"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.disable_password_authentication == true && azurerm_linux_virtual_machine.this.admin_password == null && one(azurerm_linux_virtual_machine.this.admin_ssh_key).public_key == var.ssh_public_key
    error_message = "the given key must be the only way in, with password sign-in off"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.secure_boot_enabled == true && azurerm_linux_virtual_machine.this.vtpm_enabled == true
    error_message = "the machine must be a trusted launch one"
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.this.identity).type == "UserAssigned" && one(azurerm_linux_virtual_machine.this.identity).identity_ids == toset([module.identity.id])
    error_message = "the machine must run as its own identity and no other"
  }

  assert {
    condition     = azurerm_network_security_rule.no_internet.direction == "Inbound" && azurerm_network_security_rule.no_internet.access == "Deny" && azurerm_network_security_rule.no_internet.priority == 100 && azurerm_network_security_rule.no_internet.source_address_prefix == "Internet" && azurerm_network_security_rule.no_internet.protocol == "*" && azurerm_network_security_rule.no_internet.destination_port_range == "*" && azurerm_network_security_rule.no_internet.source_port_range == "*" && azurerm_network_security_rule.no_internet.destination_address_prefix == "*" && azurerm_network_security_rule.no_internet.network_security_group_name == azurerm_network_security_group.this.name
    error_message = "nothing from the internet may come in, ahead of every other rule"
  }

  assert {
    condition     = azurerm_network_interface_security_group_association.this.network_interface_id == azurerm_network_interface.this.id && azurerm_network_interface_security_group_association.this.network_security_group_id == azurerm_network_security_group.this.id
    error_message = "the security group must be on the machine's interface"
  }

  # None of the three sizes has a temporary disk: Azure refuses a resize between sizes with one and without.
  assert {
    condition     = azurerm_linux_virtual_machine.this.size == "Standard_B2als_v2" && azurerm_linux_virtual_machine.this.os_disk[0].disk_size_gb == 50 && azurerm_linux_virtual_machine.this.custom_data == null
    error_message = "a small machine with the default disk, and nothing to run at first start"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.os_disk[0].storage_account_type == "StandardSSD_LRS"
    error_message = "the disk must be a standard SSD"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.allow_extension_operations == true
    error_message = "the backup extension needs extension operations"
  }

  # Without a storage account of one's own, the log is in Azure's.
  assert {
    condition     = length(azurerm_linux_virtual_machine.this.boot_diagnostics) == 1 && try(azurerm_linux_virtual_machine.this.boot_diagnostics[0].storage_account_uri, null) == null
    error_message = "boot diagnostics must be on, in storage that Azure manages"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.tags == tomap({ app = "orders" })
    error_message = "the machine must carry the tags"
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.this.source_image_reference) == { publisher = "Canonical", offer = "ubuntu-24_04-lts", sku = "server", version = "latest" }
    error_message = "the image must be Ubuntu 24.04 LTS, Gen2"
  }

  assert {
    condition     = output.instance_identity == "88888888-8888-8888-8888-888888888888" && output.private_ip == "10.20.1.5" && output.instance_id == azurerm_linux_virtual_machine.this.id
    error_message = "the outputs must be those of the machine and its identity"
  }

  assert {
    condition     = azurerm_resource_group.this.name == "acme-orders-dev-vm" && azurerm_resource_group.this.tags == tomap({ app = "orders" }) && azurerm_resource_group.this.location == "eastus"
    error_message = "the group must follow the naming pattern and carry the tags"
  }
}

run "backups" {
  variables {
    backup_days   = 90
    snapshot_days = 5
  }

  assert {
    condition     = jsonencode(module.identity.grants) == "{}"
    error_message = "the machine's identity is given no role"
  }

  assert {
    condition     = azurerm_backup_policy_vm.this.retention_daily[0].count == 90 && azurerm_backup_policy_vm.this.backup[0].frequency == "Daily"
    error_message = "a backup each day, kept backup_days"
  }

  assert {
    condition     = azurerm_backup_policy_vm.this.instant_restore_retention_days == 5 && azurerm_backup_policy_vm.this.policy_type == "V2"
    error_message = "snapshots kept snapshot_days, with the policy that trusted launch needs"
  }

  assert {
    condition     = azurerm_backup_protected_vm.this.source_vm_id == azurerm_linux_virtual_machine.this.id && azurerm_backup_protected_vm.this.backup_policy_id == azurerm_backup_policy_vm.this.id && azurerm_backup_protected_vm.this.recovery_vault_name == azurerm_recovery_services_vault.this.name
    error_message = "the machine must be protected by this policy in this vault"
  }

  assert {
    condition     = azurerm_backup_protected_vm.this.protection_state == "Protected"
    error_message = "backups must be on"
  }

  # Either list would leave a disk out of the backup.
  assert {
    condition     = azurerm_backup_protected_vm.this.exclude_disk_luns == null && azurerm_backup_protected_vm.this.include_disk_luns == null
    error_message = "every disk must be backed up"
  }

  assert {
    condition     = azurerm_backup_policy_vm.this.timezone == "UTC" && azurerm_backup_policy_vm.this.backup[0].time == "23:00"
    error_message = "the backup must run at 23:00 UTC, as the README says"
  }

  assert {
    condition     = one(azurerm_recovery_services_vault.this.monitoring).alerts_for_all_job_failures_enabled == true
    error_message = "a failed backup job must raise an alert"
  }

  # A restore into a staging storage account goes through it.
  assert {
    condition     = one(azurerm_recovery_services_vault.this.identity).type == "SystemAssigned"
    error_message = "the vault must have an identity of its own"
  }

  assert {
    condition     = azurerm_recovery_services_vault.this.tags == tomap({ app = "orders" })
    error_message = "the vault must carry the tags"
  }

  # Immutable: Azure refuses to delete backups, so a removal stops there. Not locked, so that it can be
  # removed on purpose.
  assert {
    condition     = azurerm_recovery_services_vault.this.immutability == "Unlocked" && azurerm_recovery_services_vault.this.public_network_access_enabled == false && azurerm_recovery_services_vault.this.storage_mode_type == "ZoneRedundant"
    error_message = "the vault must be immutable, private and keep its data in the region"
  }

  # Azure Backup makes <prefix>1, and the account's policy refuses a group without the company's tags.
  assert {
    condition     = azurerm_resource_group.restore.name == "${azurerm_backup_policy_vm.this.instant_restore_resource_group[0].prefix}1" && azurerm_resource_group.restore.name == "acme-orders-dev-vm_rp1" && azurerm_resource_group.restore.tags == tomap({ app = "orders" })
    error_message = "the group for restore points must be made with the tags, under the name Azure Backup will use"
  }
}

# Settings that are not the defaults must reach the resources.
run "other_disk_and_subnet" {
  state_key = "other"

  variables {
    disk_gb = 200
    subnet  = "data"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.os_disk[0].disk_size_gb == 200
    error_message = "disk_gb must be the size of the disk"
  }

  assert {
    condition     = azurerm_network_interface.this.ip_configuration[0].subnet_id == var.context.network.subnets[1]
    error_message = "subnet must pick the subnet of that name"
  }
}

# A state of its own: the machine of the runs above was made without a script.
run "first_start" {
  state_key = "scripted"

  variables {
    cloud_init = "#!/bin/sh\necho one\n"
    size       = "large"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.custom_data == base64encode("#!/bin/sh\necho one\n")
    error_message = "cloud_init must reach the machine as custom data"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.size == "Standard_D4s_v5"
    error_message = "large must be Standard_D4s_v5"
  }
}

# cloud-init would not run again, and custom data replaces the machine: a change does nothing.
run "changed_script" {
  state_key = "scripted"

  variables {
    cloud_init = "#!/bin/sh\necho two\n"
    size       = "medium"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.custom_data == base64encode("#!/bin/sh\necho one\n")
    error_message = "a later cloud_init must change nothing"
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.size == "Standard_D2s_v5"
    error_message = "medium must be Standard_D2s_v5"
  }
}

run "no_subnet" {
  command = plan

  variables {
    subnet = "elsewhere"
  }

  expect_failures = [var.subnet]
}

run "no_network" {
  command = plan

  variables {
    context = {
      boundary = { cloud = "azure", id = "acme-orders-dev", region = "eastus" }
      naming   = { pattern = "acme-orders-dev-{resource}" }
      tags     = {}
      network  = null
    }
  }

  expect_failures = [var.context]
}

run "small_disk" {
  command   = plan
  state_key = "small_disk"

  variables {
    disk_gb = 29
  }

  expect_failures = [azurerm_linux_virtual_machine.this]
}

run "private_key" {
  command = plan

  variables {
    ssh_public_key = "-----BEGIN OPENSSH PRIVATE KEY-----"
  }

  expect_failures = [var.ssh_public_key]
}

run "not_cloud_init" {
  command = plan

  variables {
    cloud_init = "packages: [nginx]"
  }

  expect_failures = [var.cloud_init]
}
