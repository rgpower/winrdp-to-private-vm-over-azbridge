output "resource_group_name" {
  value = azurerm_resource_group.demo.name
}

output "vm_private_ip" {
  value = azurerm_network_interface.vm.private_ip_address
}

output "client_config" {
  description = "Key-free azbridge client configuration; authentication uses the local Azure credential chain."
  value = yamlencode({
    AzureRelayEndpoint = "sb://${azurerm_relay_namespace.demo.name}.servicebus.windows.net/"
    LocalForward = [{
      BindAddress = "127.1.0.2"
      BindPort    = 13389
      PortName    = "rdp"
      RelayName   = azurerm_relay_hybrid_connection.rdp.name
    }]
    LogLevel = "INFO"
  })
}

output "relay_hybrid_connection_id" {
  description = "Scope for manually assigning Azure Relay Listener and Sender."
  value       = azurerm_relay_hybrid_connection.rdp.id
}

output "bridge_identity_principal_id" {
  description = "Object ID of the VM's user-assigned identity; assign Azure Relay Listener to this principal."
  value       = azurerm_user_assigned_identity.bridge.principal_id
}

output "bridge_identity_client_id" {
  description = "Client ID used by the VM service to select its user-assigned identity."
  value       = azurerm_user_assigned_identity.bridge.client_id
}
