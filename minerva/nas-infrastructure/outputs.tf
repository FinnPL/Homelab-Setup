output "nas" {
  description = "The NAS VM"
  value = {
    vmid    = proxmox_virtual_environment_vm.nas.vm_id
    address = local.minerva.hosts.nas.ipv4
  }
}
