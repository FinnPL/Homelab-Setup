data "terraform_remote_state" "vault" {
  backend = "s3"

  config = {
    bucket = "finnpl-homelab-tfstate-1766068376"
    key    = "vault/terraform.tfstate"
    region = "eu-central-1"
  }
}

locals {
  vieta = jsondecode(file("${path.module}/../../inventory/vieta.json")).inventory.vieta
  hosts = local.vieta.hosts

  vault_user_ca_authorized_key = format(
    "cert-authority,principals=\"root\" %s",
    trimspace(file("${path.module}/../../inventory/trust/vault_user_ca.pub"))
  )

  proxmox_host_ip = local.hosts.nuc.ipv4
  athena_gateway  = local.vieta.vlans.athena.gateway
  athena_vlan_id  = local.vieta.vlans.athena.vlan
  athena_subnet   = local.vieta.vlans.athena.network

  services_vlan_id = local.vieta.vlans.services.vlan
  services_subnet  = local.vieta.vlans.services.network

  windows_server_ip  = local.hosts.win.ipv4
  nfs_server_ip      = local.hosts.nfs.ipv4
  windows_server_mac = local.hosts.win.mac
  nfs_server_mac     = local.hosts.nfs.mac

  # Talos nodes by inventory host: vm is a Proxmox VM on the NUC, pi a Raspberry Pi.
  talos_node_kinds = {
    cp1 = "vm"
    db1 = "vm"
    pi1 = "pi"
    pi2 = "pi"
    pi3 = "pi"
  }

  talos_controlplane_ip = local.hosts[local.vieta.cluster.controlplane].ipv4
  talos_db_worker_ip    = local.hosts.db1.ipv4
  talos_pi_ips          = [for name, kind in local.talos_node_kinds : local.hosts[name].ipv4 if kind == "pi"]
}
