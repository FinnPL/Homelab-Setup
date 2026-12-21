# Home Manager module: access to the homelab from an admin machine.
#
# Import it from a Home Manager configuration through the flake:
#   imports = [inputs.homelab.homeManagerModules.default];
#
# Everything is short-lived issued and renew by Vault while the Vault token lasts.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inventory = site: (lib.importJSON ../inventory/${site}.json).inventory.${site};

  homelab = pkgs.callPackage ./package.nix {};

  # talosctl renews its client certificates before every call.
  talosctl = pkgs.writeShellScriptBin "talosctl" ''
    if [ -s "$HOME/.vault-token" ]; then
      ${homelab}/bin/homelab talos-refresh || true
    fi
    exec ${pkgs.talosctl}/bin/talosctl "$@"
  '';

  fplnet =
    lib.mapAttrs (name: r: {
      address = r.ssh;
      aliases = lib.unique ([name] ++ r.principals);
    })
    (inventory "fplnet").routers;

  vieta =
    lib.mapAttrs (name: h: {
      address = h.ipv4;
      aliases = [name h.dns];
    })
    (lib.filterAttrs (_: h: h.vaultSsh or false) (inventory "vieta").hosts);

  hostBlocks = hosts:
    lib.mapAttrs' (_: h:
      lib.nameValuePair "Host ${lib.concatStringsSep " " h.aliases}" {
        HostName = h.address;
        User = "root";
      })
    hosts;

  certBlock = role: hosts: {
    header = ''Match host ${lib.concatStringsSep "," (lib.unique (lib.concatMap (h: h.aliases ++ [h.address]) (lib.attrValues hosts)))} exec "${homelab}/bin/homelab ssh-cert ${role}"'';
    IdentityFile = "~/.ssh/homelab_vault";
    CertificateFile = "~/.ssh/homelab_vault-${role}-cert.pub";
    IdentitiesOnly = "yes";
  };

  homeDir = config.home.homeDirectory;
in {
  home = {
    packages = with pkgs; [
      homelab
      vault-bin
      talosctl
      kubectl
      kubectx
      kubernetes-helm
      cilium-cli
      hubble
      argocd
      kyverno
      kubeconform
      stern
    ];

    sessionVariables = {
      VAULT_ADDR = "https://vault.cloud.lippok.dev";
      KUBECONFIG = "${homeDir}/.kube/homelab.yaml:${homeDir}/.kube/config";
      TALOSCONFIG = "${homeDir}/.talos/homelab.yaml";
    };

    file.".ssh/known_hosts.homelab".text = ''
      @cert-authority * ${lib.removeSuffix "\n" (builtins.readFile ../inventory/trust/vault_host_ca.pub)}
    '';
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings =
      hostBlocks (fplnet // vieta)
      // {
        homelab-fplnet = certBlock "fplnet" fplnet;
        homelab-vieta = certBlock "homelab" vieta;
        "*" = {
          UserKnownHostsFile = "~/.ssh/known_hosts ~/.ssh/known_hosts.homelab";
          ServerAliveInterval = 30;
        };
      };
  };
}
