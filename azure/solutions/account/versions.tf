terraform {
  required_version = ">= 1.11.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.16, < 6"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.14, < 1"
    }
  }
}
