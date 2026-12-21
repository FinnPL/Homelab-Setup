terraform {
  required_version = ">= 1.10.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.125.1"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0"
    }
  }
}

provider "proxmox" {
  endpoint  = "https://${local.minerva.hosts.pve.ipv4}:8006"
  api_token = var.proxmox_api_token
  insecure  = true
}

provider "talos" {}
