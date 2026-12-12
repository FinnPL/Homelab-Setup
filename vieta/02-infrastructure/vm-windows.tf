# Windows 11 for iCloud for Windows
# iCloud Photos with Advanced Data Protection only from from a trusted Apple client.
# Installed unattended from windows/ (answer ISO + setup.ps1).
# The import lives in vieta/icloud-import

locals {
  windows_iso          = "windows-11.iso"
  windows_unattend_iso = "win11-unattend.iso"
  windows_files        = ["autounattend.xml", "setup.ps1", "build-iso.sh"]
}

resource "terraform_data" "windows_unattend_iso" {
  triggers_replace = concat(
    [for f in local.windows_files : filesha256("${path.module}/windows/${f}")],
    [var.windows_apollo_user, var.windows_install_revision],
  )

  provisioner "local-exec" {
    command = "${path.module}/windows/build-iso.sh"
    environment = {
      ADMIN_PASSWORD  = var.windows_admin_password
      APOLLO_HOST     = local.hosts.apollo.dns
      APOLLO_USER     = var.windows_apollo_user
      APOLLO_PASSWORD = var.windows_apollo_password
      PRODUCT_KEY     = var.windows_product_key
      # Prometheus scrapes from its node's address
      METRICS_ALLOW_FROM = join(",", [for h in local.hosts : h.ipv4 if try(h.k8sNode, null) != null])
      PVE_HOST           = local.proxmox_host_ip
      PVE_USER           = var.proxmox_ssh_user
      SSHPASS            = var.proxmox_ssh_password
      ISO_STORAGE        = var.proxmox_iso_storage
      ISO_NAME           = local.windows_unattend_iso
    }
  }
}

resource "terraform_data" "windows_install" {
  input = var.windows_install_revision
}

moved {
  from = proxmox_virtual_environment_vm.windows_server
  to   = proxmox_virtual_environment_vm.windows
}

resource "proxmox_virtual_environment_vm" "windows" {
  name      = var.windows_vm_config.name
  node_name = var.proxmox_node
  vm_id     = var.windows_vm_config.vmid

  description = <<-EOT
    Windows 11 for iCloud Photos - Managed by Terraform
    IP: ${local.windows_server_ip}
    Network: Athena VLAN ${local.athena_vlan_id}
  EOT
  tags        = ["terraform", "windows", "icloud"]

  on_boot = true
  started = false

  machine = "q35"
  bios    = "ovmf"

  cpu {
    cores   = var.windows_vm_config.cores
    sockets = 1
    type    = "host"
  }

  memory {
    dedicated = var.windows_vm_config.memory
  }

  efi_disk {
    datastore_id      = var.proxmox_storage
    file_format       = "raw"
    type              = "4m"
    pre_enrolled_keys = true
  }

  tpm_state {
    datastore_id = var.proxmox_storage
    version      = "v2.0"
  }

  disk {
    datastore_id = var.nfs_hdd_storage
    file_format  = "raw"
    interface    = "scsi0"
    size         = var.windows_vm_config.disk_size
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  cdrom {
    file_id   = "${var.proxmox_iso_storage}:iso/${local.windows_iso}"
    interface = "ide2"
  }

  boot_order = ["scsi0", "ide2"]

  scsi_hardware = "virtio-scsi-single"

  network_device {
    bridge      = var.proxmox_bridge
    model       = "virtio"
    mac_address = local.windows_server_mac
  }

  vga {
    type   = "std"
    memory = 64
  }

  agent {
    enabled = true
    type    = "virtio"
  }

  operating_system {
    type = "win11"
  }

  lifecycle {
    ignore_changes = [
      cdrom,
      started,
    ]
    replace_triggered_by = [terraform_data.windows_install]
  }

  depends_on = [terraform_data.windows_unattend_iso, terraform_data.windows_install]

  provisioner "local-exec" {
    command = <<-EOT
      sshpass -e ssh -o StrictHostKeyChecking=yes ${var.proxmox_ssh_user}@${local.proxmox_host_ip} '
        set -e
        qm set ${var.windows_vm_config.vmid} -ide3 ${var.proxmox_iso_storage}:iso/virtio-win-stable.iso,media=cdrom
        qm set ${var.windows_vm_config.vmid} -ide0 ${var.proxmox_iso_storage}:iso/${local.windows_unattend_iso},media=cdrom
        qm start ${var.windows_vm_config.vmid}
        for i in $(seq 1 20); do qm sendkey ${var.windows_vm_config.vmid} ret; sleep 1; done
      '
    EOT
    environment = {
      SSHPASS = var.proxmox_ssh_password
    }
  }
}

output "windows_vm" {
  description = "Windows 11 iCloud VM details"
  value = {
    vmid        = proxmox_virtual_environment_vm.windows.vm_id
    name        = proxmox_virtual_environment_vm.windows.name
    ip_address  = local.windows_server_ip
    mac_address = local.windows_server_mac
    gateway     = local.athena_gateway
    vlan_id     = local.athena_vlan_id
  }
}
