variable "subscription_id" {
  description = "Azure subscription ID for the demo."
  type        = string
}

variable "location" {
  description = "Azure region for all resources."
  type        = string
  default     = "eastus2"
}

variable "relay_namespace_name" {
  description = "Globally unique Azure Relay namespace name."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create for the demo."
  type        = string
  default     = "rg-azbridge-demo"
}

variable "vm_size" {
  description = "Windows VM size available in the selected region."
  type        = string
  default     = "Standard_D2s_v5"
}

variable "admin_username" {
  description = "Local Windows administrator username."
  type        = string
  default     = "demoadmin"
}

variable "admin_password" {
  description = "Local Windows administrator password; Azure requires a complex password."
  type        = string
  sensitive   = true
}
