{inventory, ...}: let
  host = inventory.fplnet.routers.er1-ams1;
in {
  imports = [
    ./disk-config.nix
    ./hardware.nix
    ./bgp.nix
    ../../modules/backbone.nix
    ../../modules/backbone-bgp.nix
    ./interix.nix
    ../../modules/base.nix
    ../../modules/rosenpass.nix
    ../../modules/rpki.nix
    ../../modules/bgp-filters.nix
    ../../modules/kernel-routing.nix
    ../../modules/anti-spoofing.nix
    ../../modules/site-nat.nix
    ../../modules/haproxy.nix
    ../../modules/fplnet-net.nix
    ../../modules/lippok-dev.nix
    ../../modules/anycast.nix
    ../../modules/live.nix
    ../../modules/looking-glass.nix
  ];

  boot.loader = {
    systemd-boot = {
      enable = true;
      configurationLimit = 10;
    };
    efi.canTouchEfiVariables = false;
  };

  networking.hostName = "er1-ams1";

  fplnet.rpki.validator = true;

  systemd.network.networks."10-uplink" = {
    matchConfig.MACAddress = "bc:24:11:9f:03:19";
    address = [
      host.uplink.v4
      host.uplink.v6
    ];
    routes = [
      {Gateway = "188.65.164.1";}
      # Source from the loopback so traceroute shows er1.ams1.fplnet.net.
      {
        Gateway = "2602:fa7e:17::1";
        PreferredSource = host.loopback;
      }
    ];
    networkConfig = {
      IPv6AcceptRA = false;
      LinkLocalAddressing = "ipv6";
    };
  };
}
