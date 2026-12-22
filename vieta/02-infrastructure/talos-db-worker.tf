# Temporary worker for DB and other block-storage workloads until NAS iSCSI/NFS replaces this node and the Proxmox NFS server.

locals {
  federated = {
    for site in local.vieta.prometheus.federates : site => jsondecode(file("${path.module}/../../inventory/${site}.json")).inventory[site]
  }
  federation_targets = [for site, inv in local.federated : inv.hosts[inv.prometheus.host].ipv4]
}

data "talos_machine_configuration" "db_worker" {
  cluster_name     = var.cluster_name
  cluster_endpoint = local.cluster_endpoint
  machine_type     = "worker"
  machine_secrets  = talos_machine_secrets.this.machine_secrets

  talos_version      = local.talos_version
  kubernetes_version = local.kubernetes_version

  config_patches = concat(local.talos_base_patches, local.talos_kind_patches.vm, [
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      labels = {
        "dedicated" = "database"
      }
    }),
    # Prometheus runs here: the Prometheuses it federates are reached over the site link through gw1-aah1
    yamlencode({
      machine = {
        network = {
          interfaces = [
            {
              interface = local.talos_kinds.vm.nic
              dhcp      = true
              routes = [
                for target in local.federation_targets : {
                  network = "${target}/32"
                  gateway = split("/", local.gw1_aah1.uplink.v4)[0]
                }
              ]
            }
          ]
        }
      }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      "$patch"   = "delete"
    }),
    yamlencode({
      machine = {
        kubelet = {
          image                               = "ghcr.io/siderolabs/kubelet:v${local.kubernetes_version}"
          defaultRuntimeSeccompProfileEnabled = true
          disableManifestsDirectory           = true
          clusterDNS                          = local.k8s_cluster_dns
          extraArgs = {
            "register-with-taints" = "dedicated=database:NoSchedule"
          }
          extraMounts = [
            {
              destination = "/var/lib/local-path-provisioner"
              type        = "bind"
              source      = "/var/lib/local-path-provisioner"
              options     = ["bind", "rshared", "rw"]
            }
          ]
        }
      }
    }),
  ])
}

resource "proxmox_virtual_environment_vm" "talos_db_worker" {
  name      = var.talos_db_worker_config.name
  node_name = var.proxmox_node
  vm_id     = var.talos_db_worker_config.vmid

  description = <<-EOT
    Talos Kubernetes Worker (DB) - Managed by Terraform
    IP: ${local.talos_db_worker_ip}
    Cluster: ${var.cluster_name}
    Network: Athena VLAN ${local.athena_vlan_id}
  EOT
  tags        = ["terraform", "talos", "kubernetes", "worker", "db"]

  on_boot = true
  started = true

  machine = "q35"
  bios    = "ovmf"

  boot_order = ["scsi0", "ide0"]

  cpu {
    cores   = var.talos_db_worker_config.cores
    sockets = 1
    type    = "host"
  }

  memory {
    dedicated = var.talos_db_worker_config.memory
  }

  efi_disk {
    datastore_id      = var.proxmox_storage
    file_format       = "raw"
    type              = "4m"
    pre_enrolled_keys = false
  }

  disk {
    datastore_id = var.proxmox_storage
    file_format  = "raw"
    interface    = "scsi0"
    size         = var.talos_db_worker_config.disk_size
    iothread     = true
    discard      = "on"
    ssd          = true
  }

  cdrom {
    file_id   = proxmox_virtual_environment_download_file.talos_iso.id
    interface = "ide0"
  }

  scsi_hardware = "virtio-scsi-single"

  network_device {
    bridge      = var.proxmox_bridge
    model       = "virtio"
    mac_address = local.hosts.db1.mac
  }

  # Leg in the services VLAN
  network_device {
    bridge      = var.proxmox_bridge
    model       = "virtio"
    mac_address = local.hosts.db1.servicesMac
    vlan_id     = local.services_vlan_id
  }

  serial_device {}

  vga {
    type = "std"
  }

  agent {
    enabled = true
    type    = "virtio"
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    ignore_changes = [
      started,
    ]
  }
}

resource "talos_machine_configuration_apply" "db_worker" {
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.db_worker.machine_configuration
  node                        = local.talos_db_worker_ip
  endpoint                    = local.talos_db_worker_ip
  config_patches              = local.talos_node_patches.db1

  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_vm.talos_db_worker]
  }

  depends_on = [
    talos_machine_bootstrap.this,
    proxmox_virtual_environment_vm.talos_db_worker
  ]
}
