# The `homelab` command: Vault login and short-lived kube/talos/ssh certificates (see ./homelab.sh).
{
  lib,
  writeShellApplication,
  writeText,
  curl,
  jq,
  yq-go,
  coreutils,
  openssh,
  hostname,
  vault-bin,
}: let
  sites =
    lib.mapAttrs' (file: _: let
      site = lib.removeSuffix ".json" file;
    in
      lib.nameValuePair site (lib.importJSON ../inventory/${file}).inventory.${site})
    (lib.filterAttrs (file: type: type == "regular" && lib.hasSuffix ".json" file) (builtins.readDir ../inventory));

  # site -> { server, endpoints, nodes, k8s_ca, talos_ca, pki }
  clusters =
    lib.mapAttrs (site: s: let
      controlplane = s.hosts.${s.cluster.controlplane}.ipv4;
    in {
      server = "https://${controlplane}:6443";
      endpoints = [controlplane];
      nodes = [controlplane];
      k8s_ca = "${../inventory/trust/${site}-k8s-ca.crt}";
      talos_ca = "${../inventory/trust/${site}-talos-ca.crt}";
      inherit (s.cluster) pki;
    })
    (lib.filterAttrs (_: s: s ? cluster) sites);
in
  writeShellApplication {
    name = "homelab";
    runtimeInputs = [curl jq yq-go coreutils openssh hostname vault-bin];
    text =
      ''
        CLUSTERS_JSON=${writeText "homelab-clusters.json" (builtins.toJSON clusters)}
      ''
      + builtins.readFile ./homelab.sh;
  }
