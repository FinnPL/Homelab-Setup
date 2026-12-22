{
  config,
  inventory,
  lib,
  ...
}: let
  site = inventory.minerva;
in {
  imports = [
    ./disk-config.nix
    ./hardware.nix
    ../../modules/base.nix
    ../../modules/zfs.nix
    ../../modules/backup-pull.nix
    ../../modules/monitoring.nix
  ];

  services.chrony = {
    enable = true;
    servers = [];
    extraConfig =
      lib.concatMapStrings (address: "server ${address} iburst prefer\n") config.networking.timeServers
      + "pool 0.nixos.pool.ntp.org iburst maxsources 3\n";
  };

  networking = {
    timeServers = [inventory.vieta.hosts.ntp1.ipv4];
    hostName = "nas";
    domain = "minerva.lippok.dev";
    hostId = "2fd3dd8a";
  };

  systemd.network.networks."10-lan" = {
    matchConfig.Type = "ether";
    address = ["${site.hosts.nas.ipv4}/${builtins.elemAt (builtins.split "/" site.vlans.athena.network) 2}"];
    routes = [
      {Gateway = site.vlans.athena.gateway;}
      # Apollo, over the site link (fplnet/nixos/modules/site-link.nix)
      {
        Destination = "${inventory.vieta.hosts.apollo.ipv4}/32";
        Gateway = site.hosts.gw1-fbg1.ipv4;
      }
    ];
    dns = [site.vlans.athena.gateway];
    networkConfig.IPv6AcceptRA = false;
  };

  # Neither Vault nor CI can open a root shell here; only the YubiKeys in inventory/trust/admin-keys.pub.
  minerva.ssh = {
    trustVaultCA = false;
    inherit (inventory) adminKeys;
  };

  minerva.monitoring.scrapeSources = [site.vlans.athena.network];
  services.prometheus.exporters = {
    node.port = site.hosts.nas.exporters.node;
    smartctl.port = site.hosts.nas.exporters.smartctl;
  };

  # Synology DSM
  minerva.backupPulls.apollo = {
    host = inventory.vieta.hosts.apollo.ipv4;
    user = "minerva-pull";
    knownHosts = ../../files/apollo_known_hosts;
    paths = [
      "/volume1/homes/Paul"
      "/volume1/homes/Mandy"
      "/volume1/homes/icloud-import" # iCloud Photos, imported by the Windows VM
    ];
    # DSM thumbnails/metadata, recycle bins and its own snapshots.
    excludes = ["@eaDir" "#recycle" "#snapshot" "Thumbs.db" ".DS_Store"];
  };
}
