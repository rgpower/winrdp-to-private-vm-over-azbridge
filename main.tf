resource "azurerm_resource_group" "demo" {
  name     = var.resource_group_name
  location = var.location
}

resource "azurerm_relay_namespace" "demo" {
  name                = var.relay_namespace_name
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
  sku_name            = "Standard"
}

resource "azurerm_relay_hybrid_connection" "rdp" {
  name                          = "rdp"
  resource_group_name           = azurerm_resource_group.demo.name
  relay_namespace_name          = azurerm_relay_namespace.demo.name
  requires_client_authorization = true
}

resource "azurerm_user_assigned_identity" "bridge" {
  name                = "id-azbridge-demo"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
}

resource "azurerm_virtual_network" "demo" {
  name                = "vnet-azbridge-demo"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
  address_space       = ["10.42.0.0/16"]
}

resource "azurerm_subnet" "demo" {
  name                            = "vm"
  resource_group_name             = azurerm_resource_group.demo.name
  virtual_network_name            = azurerm_virtual_network.demo.name
  address_prefixes                = ["10.42.1.0/24"]
  default_outbound_access_enabled = false
}

resource "azurerm_network_security_group" "demo" {
  name                = "nsg-azbridge-demo"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location

  security_rule {
    name                       = "deny-all-inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "demo" {
  subnet_id                 = azurerm_subnet.demo.id
  network_security_group_id = azurerm_network_security_group.demo.id
}

resource "azurerm_public_ip" "outbound" {
  name                = "pip-azbridge-egress"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_nat_gateway" "demo" {
  name                = "nat-azbridge-demo"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location
  sku_name            = "Standard"
}

resource "azurerm_nat_gateway_public_ip_association" "demo" {
  nat_gateway_id       = azurerm_nat_gateway.demo.id
  public_ip_address_id = azurerm_public_ip.outbound.id
}

resource "azurerm_subnet_nat_gateway_association" "demo" {
  subnet_id      = azurerm_subnet.demo.id
  nat_gateway_id = azurerm_nat_gateway.demo.id
}

resource "azurerm_network_interface" "vm" {
  name                = "nic-azbridge-demo"
  resource_group_name = azurerm_resource_group.demo.name
  location            = azurerm_resource_group.demo.location

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.demo.id
    private_ip_address_allocation = "Dynamic"
  }

  depends_on = [
    azurerm_subnet_nat_gateway_association.demo,
    azurerm_nat_gateway_public_ip_association.demo,
    azurerm_subnet_network_security_group_association.demo,
  ]
}

resource "azurerm_windows_virtual_machine" "demo" {
  name                  = "vm-azbridge"
  resource_group_name   = azurerm_resource_group.demo.name
  location              = azurerm_resource_group.demo.location
  size                  = var.vm_size
  admin_username        = var.admin_username
  admin_password        = var.admin_password
  network_interface_ids = [azurerm_network_interface.vm.id]

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.bridge.id]
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = "2022-datacenter-azure-edition"
    version   = "latest"
  }
}

locals {
  server_config = yamlencode({
    AzureRelayEndpoint = "sb://${azurerm_relay_namespace.demo.name}.servicebus.windows.net/"
    RemoteForward = [{
      RelayName = azurerm_relay_hybrid_connection.rdp.name
      Host      = "127.0.0.1"
      HostPort  = 3389
      PortName  = "rdp"
    }]
    LogLevel = "INFO"
  })

  bootstrap = templatefile("${path.module}/scripts/bootstrap.ps1.tftpl", {
    config_base64 = base64encode(local.server_config)
    client_id     = azurerm_user_assigned_identity.bridge.client_id
  })
}

resource "azurerm_virtual_machine_extension" "bridge" {
  name                 = "install-azbridge"
  virtual_machine_id   = azurerm_windows_virtual_machine.demo.id
  publisher            = "Microsoft.Compute"
  type                 = "CustomScriptExtension"
  type_handler_version = "1.10"

  protected_settings = jsonencode({
    commandToExecute = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \"& ([ScriptBlock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('${base64encode(local.bootstrap)}'))))\""
  })
}
