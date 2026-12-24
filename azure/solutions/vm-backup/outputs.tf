output "instance_id" {
  description = "Resource ID of the virtual machine."
  value       = azurerm_linux_virtual_machine.this.id
}

output "private_ip" {
  description = "Its address on the company network. A machine made anew may get another."
  value       = azurerm_linux_virtual_machine.this.private_ip_address
}

output "instance_identity" {
  description = "Object (principal) ID of the managed identity the machine runs as, for granting it roles."
  value       = module.identity.principal_id
}
