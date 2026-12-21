# The host's address comes from inventory/minerva.json.
locals {
  minerva = jsondecode(file("${path.module}/../../inventory/minerva.json")).inventory.minerva
}

variable "pve_node" {
  description = "Proxmox node name"
  type        = string
  default     = "pve"
}

variable "proxmox_api_token" {
  description = "API token terraform@pve!minerva (kv/minerva/proxmox api-token): guests in the pool minerva, never the NAS VM"
  type        = string
  sensitive   = true
}

variable "pve_pool" {
  description = "Proxmox pool the token may create guests in"
  type        = string
  default     = "minerva"
}

variable "pve_storage" {
  description = "Proxmox storage for VM disks"
  type        = string
  default     = "local-zfs"
}

variable "gw1_fbg1_config" {
  description = "FPLNET gateway VM (addresses come from inventory/minerva.json)"
  type = object({
    vmid      = number
    cores     = number
    memory    = number
    disk_size = number
  })
  default = {
    vmid      = 495
    cores     = 2
    memory    = 2048
    disk_size = 16
  }
}

variable "talos_nodes" {
  description = "Talos VMs by inventory host (addresses come from inventory/minerva.json)"
  type = map(object({
    role      = string
    vmid      = number
    cores     = number
    memory    = number
    disk_size = number
    # Disk for the local-path user volume
    data_disk_size = optional(number)
  }))
  default = {
    cp1 = { role = "controlplane", vmid = 460, cores = 4, memory = 5120, disk_size = 32 }
    w1  = { role = "worker", vmid = 461, cores = 6, memory = 10240, disk_size = 120, data_disk_size = 40 }
  }
}
