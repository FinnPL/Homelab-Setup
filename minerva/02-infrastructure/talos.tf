# Minerva's Talos cluster: VMs on the Proxmox host, one leg on Athena and one on the services network.

data "terraform_remote_state" "vault" {
  backend = "s3"

  config = {
    bucket = "finnpl-homelab-tfstate-1766068376"
    key    = "vault/terraform.tfstate"
    region = "eu-central-1"
  }
}

locals {
  talos_versions     = yamldecode(file("${path.module}/talos-versions.yaml"))
  talos_version      = local.talos_versions.talos
  kubernetes_version = local.talos_versions.kubernetes

  services         = local.minerva.vlans.services
  services_gateway = local.fplnet.routers["gw1-fbg1"].interfaces.services

  talos_nodes = {
    for name, node in var.talos_nodes : name => merge(node, local.minerva.hosts[name], {
      athena_cidr    = "${local.minerva.hosts[name].ipv4}/${split("/", local.athena.network)[1]}"
      services_cidr  = "${local.minerva.hosts[name].services}/${split("/", local.services.network)[1]}"
      services6_cidr = "${trimsuffix(local.services.ipv6Network, "/64")}${split(".", local.minerva.hosts[name].ipv4)[3]}/64"
    })
  }

  controlplane     = one([for node in local.talos_nodes : node if node.role == "controlplane"])
  cluster_name     = "minerva"
  cluster_endpoint = "https://${local.controlplane.ipv4}:6443"
}

resource "talos_image_factory_schematic" "vm" {
  schematic = yamlencode({
    customization = {
      systemExtensions = {
        officialExtensions = ["siderolabs/qemu-guest-agent"]
      }
    }
  })
}

resource "proxmox_download_file" "talos_iso" {
  content_type = "iso"
  datastore_id = "local"
  node_name    = var.pve_node
  file_name    = "talos-${local.talos_version}-nocloud-amd64.iso"
  url          = "https://factory.talos.dev/image/${talos_image_factory_schematic.vm.id}/${local.talos_version}/nocloud-amd64.iso"
  overwrite    = false

  lifecycle {
    create_before_destroy = true
  }
}

resource "proxmox_virtual_environment_vm" "talos" {
  for_each = local.talos_nodes

  name        = each.value.k8sNode
  node_name   = var.pve_node
  vm_id       = each.value.vmid
  pool_id     = var.pve_pool
  description = "Talos ${each.value.role} of Minerva's cluster. Managed by Terraform."
  tags        = ["kubernetes", "talos", "terraform"]

  on_boot             = true
  started             = true
  reboot_after_update = false

  machine    = "q35"
  bios       = "ovmf"
  boot_order = ["scsi0", "ide0"]

  cpu {
    cores = each.value.cores
    type  = "host"
  }

  memory {
    dedicated = each.value.memory
  }

  efi_disk {
    datastore_id      = var.pve_storage
    file_format       = "raw"
    type              = "4m"
    pre_enrolled_keys = false
  }

  disk {
    datastore_id = var.pve_storage
    file_format  = "raw"
    interface    = "scsi0"
    size         = each.value.disk_size
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  dynamic "disk" {
    for_each = each.value.data_disk_size == null ? [] : [each.value.data_disk_size]
    content {
      datastore_id = var.pve_storage
      file_format  = "raw"
      interface    = "scsi1"
      size         = disk.value
      iothread     = true
      discard      = "on"
      ssd          = true
    }
  }

  cdrom {
    file_id   = proxmox_download_file.talos_iso.id
    interface = "ide0"
  }

  scsi_hardware = "virtio-scsi-single"

  # Athena: the APIs and the IPv4 default route
  network_device {
    bridge      = "vmbr0"
    model       = "virtio"
    mac_address = each.value.mac
  }

  # Services
  network_device {
    bridge      = local.services.bridge
    model       = "virtio"
    mac_address = each.value.servicesMac
  }

  # The Athena address
  initialization {
    datastore_id = var.pve_storage
    ip_config {
      ipv4 {
        address = each.value.athena_cidr
        gateway = local.athena.gateway
      }
    }
    dns {
      servers = [local.athena.gateway]
    }
  }

  serial_device {}

  agent {
    enabled = true
    # The guest agent only runs once Talos is installed
    wait_for_ip {
      disabled = true
    }
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    # The ISO only matters until Talos is installed.
    ignore_changes = [started, cdrom]
  }
}

resource "talos_machine_secrets" "this" {}

data "talos_machine_configuration" "node" {
  for_each = local.talos_nodes

  cluster_name       = local.cluster_name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = each.value.role
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = local.talos_version
  kubernetes_version = local.kubernetes_version

  config_patches = concat(
    local.talos_base_patches,
    each.value.role == "controlplane" ? local.talos_controlplane_patches : local.talos_worker_patches,
  )
}

resource "talos_machine_configuration_apply" "node" {
  for_each = local.talos_nodes

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.node[each.key].machine_configuration
  node                        = each.value.ipv4
  endpoint                    = each.value.ipv4
  config_patches              = local.talos_node_patches[each.key]

  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_vm.talos[each.key].id]
  }
}

resource "talos_machine_bootstrap" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.controlplane.ipv4
  endpoint             = local.controlplane.ipv4

  depends_on = [talos_machine_configuration_apply.node]
}

resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = local.controlplane.ipv4
  endpoint             = local.controlplane.ipv4

  depends_on = [talos_machine_bootstrap.this]
}

data "talos_client_configuration" "this" {
  cluster_name         = local.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [local.controlplane.ipv4]
  nodes                = [local.controlplane.ipv4]
}
