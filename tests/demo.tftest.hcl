mock_provider "azurerm" {
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id        = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-azbridge-demo/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-azbridge-demo"
      client_id = "11111111-1111-1111-1111-111111111111"
    }
    override_during = plan
  }
}

variables {
  subscription_id      = "00000000-0000-0000-0000-000000000000"
  relay_namespace_name = "azbridge-example-unique"
  admin_password       = "Example!Password1234"
}

run "private_rdp_bridge" {
  command = plan

  assert {
    condition     = azurerm_subnet.demo.default_outbound_access_enabled == false
    error_message = "The VM subnet must not rely on default outbound access."
  }

  assert {
    condition     = azurerm_network_interface.vm.ip_configuration[0].public_ip_address_id == null
    error_message = "The VM NIC must not have a public IP."
  }

  assert {
    condition     = one(azurerm_network_security_group.demo.security_rule).access == "Deny" && one(azurerm_network_security_group.demo.security_rule).direction == "Inbound" && one(azurerm_network_security_group.demo.security_rule).source_address_prefix == "*" && one(azurerm_network_security_group.demo.security_rule).destination_port_range == "*"
    error_message = "The NSG must deny inbound traffic."
  }

  assert {
    condition     = azurerm_relay_hybrid_connection.rdp.requires_client_authorization
    error_message = "The Relay must require client authorization."
  }

  assert {
    condition     = one(azurerm_windows_virtual_machine.demo.identity).type == "UserAssigned" && one(azurerm_windows_virtual_machine.demo.identity).identity_ids == toset([azurerm_user_assigned_identity.bridge.id])
    error_message = "The VM must have the bridge's user-assigned identity attached."
  }

  assert {
    condition     = !contains(keys(yamldecode(local.server_config).RemoteForward[0]), "ConnectionString") && !contains(keys(yamldecode(output.client_config).LocalForward[0]), "ConnectionString") && yamldecode(local.server_config).AzureRelayEndpoint == "sb://azbridge-example-unique.servicebus.windows.net/" && yamldecode(output.client_config).AzureRelayEndpoint == yamldecode(local.server_config).AzureRelayEndpoint
    error_message = "Both bridge configurations must use the Relay endpoint without SAS connection strings."
  }

  assert {
    condition     = strcontains(local.bootstrap, "AZURE_CLIENT_ID=11111111-1111-1111-1111-111111111111") && strcontains(local.bootstrap, "AZURE_TOKEN_CREDENTIALS=prod")
    error_message = "The VM service must select the user-assigned identity using its own environment."
  }

  assert {
    condition     = yamldecode(output.client_config).LocalForward[0].BindAddress == "127.1.0.2" && yamldecode(output.client_config).LocalForward[0].BindPort == 13389 && yamldecode(output.client_config).LocalForward[0].PortName == "rdp"
    error_message = "The laptop must bind the expected loopback RDP tunnel."
  }

  assert {
    condition     = yamldecode(local.server_config).RemoteForward[0].Host == "127.0.0.1" && yamldecode(local.server_config).RemoteForward[0].HostPort == 3389 && yamldecode(local.server_config).RemoteForward[0].PortName == yamldecode(output.client_config).LocalForward[0].PortName && yamldecode(local.server_config).RemoteForward[0].RelayName == yamldecode(output.client_config).LocalForward[0].RelayName
    error_message = "The VM bridge must forward the same Relay and logical port to local RDP."
  }

  assert {
    condition     = length(nonsensitive(jsondecode(azurerm_virtual_machine_extension.bridge.protected_settings).commandToExecute)) < 8191
    error_message = "The Windows extension command must fit within the Windows command-line limit."
  }
}
