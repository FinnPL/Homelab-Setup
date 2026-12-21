# FPLNET gateway gw1-fbg1: routes the services network, only on a Proxmox bridge without a port.
# It boots the Debian cloud image only once, then nixos-anywhere replaces it.

locals {
  gw1_fbg1 = local.minerva.hosts["gw1-fbg1"]
  athena   = local.minerva.vlans.athena
  fplnet   = jsondecode(file("${path.module}/../../inventory/fplnet.json")).inventory.fplnet
}

resource "proxmox_virtual_environment_vm" "gw1_fbg1" {
  name        = "gw1-fbg1"
  node_name   = var.pve_node
  vm_id       = var.gw1_fbg1_config.vmid
  pool_id     = var.pve_pool
  description = "FPLNET gateway gw1.fbg1.fplnet.net (NixOS). Managed by Terraform."
  tags        = ["fplnet", "nixos", "terraform"]

  on_boot             = true
  started             = true
  reboot_after_update = false

  machine = "q35"
  bios    = "ovmf"

  boot_order = ["scsi0"]

  cpu {
    cores = var.gw1_fbg1_config.cores
    type  = "host"
  }

  memory {
    dedicated = var.gw1_fbg1_config.memory
  }

  efi_disk {
    datastore_id      = var.pve_storage
    file_format       = "raw"
    type              = "4m"
    pre_enrolled_keys = false
  }

  disk {
    datastore_id = var.pve_storage
    import_from  = proxmox_download_file.debian_cloud.id
    interface    = "scsi0"
    size         = var.gw1_fbg1_config.disk_size
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  scsi_hardware = "virtio-scsi-single"

  # Athena: management and the uplink
  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = local.gw1_fbg1.mac
  }

  # Services
  network_device {
    bridge      = local.minerva.vlans.services.bridge
    model       = "virtio"
    mac_address = local.gw1_fbg1.servicesMac
  }

  initialization {
    datastore_id = var.pve_storage
    ip_config {
      ipv4 {
        address = "${local.gw1_fbg1.ipv4}/${split("/", local.athena.network)[1]}"
        gateway = local.athena.gateway
      }
    }
    dns {
      servers = [local.athena.gateway]
    }
    # The bootstrap image takes the same logins as the installed system: the YubiKeys and Vault's fplnet certificates.
    user_account {
      username = "debian"
      keys = concat(
        [for l in split("\n", file("${path.module}/../../inventory/trust/admin-keys.pub")) : l if l != "" && !startswith(l, "#")],
        ["cert-authority,principals=\"${local.fplnet.sshPrincipal}\" ${trimspace(file("${path.module}/../../inventory/trust/vault_user_ca.pub"))}"],
      )
    }
  }

  serial_device {}

  agent {
    enabled = true
    # The Debian bootstrap image has no guest agent
    wait_for_ip {
      disabled = true
    }
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    # Only the first boot used the image and cloud-init.
    ignore_changes = [disk[0].import_from, initialization]
  }
}
