data "talos_machine_configuration" "worker" {
  cluster_name     = var.cluster_name
  cluster_endpoint = local.cluster_endpoint
  machine_type     = "worker"
  machine_secrets  = talos_machine_secrets.this.machine_secrets

  talos_version      = local.talos_version
  kubernetes_version = local.kubernetes_version

  config_patches = concat(local.talos_base_patches, local.talos_kind_patches.pi)
}

resource "talos_machine_configuration_apply" "workers" {
  for_each = { for name, node in local.talos_nodes : name => node if node.kind == "pi" }

  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.worker.machine_configuration
  node                        = each.value.ip
  endpoint                    = each.value.ip
  config_patches              = [local.talos_node_patches[each.key]]

  depends_on = [
    talos_machine_bootstrap.this
  ]
}
