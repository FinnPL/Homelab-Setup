# Minerva's FPLNET gateway: a VM on the Proxmox host
{
  inventory,
  lib,
  ...
}: let
  inherit (inventory) fplnet minerva;
  host = fplnet.routers.gw1-fbg1;
  inherit (minerva.vlans) athena services;
  servicesTable = 1100;
  # The site anycast services; only those the cluster announces arrive here (the DoH relay).
  anycast = lib.filterAttrs (_: s: lib.hasPrefix (lib.removeSuffix "::/48" fplnet.prefixes.siteAnycast + ":") s.address) fplnet.siteServices;
  anycastTcp = lib.concatLists (lib.mapAttrsToList (_: s: map (port: "${s.address} . ${toString port}") (s.tcp or [])) anycast);
  proxyPorts = lib.mapAttrsToList (_: s: "${s.address} . ${toString s.proxyPort}") (lib.filterAttrs (_: s: s ? proxyPort) anycast);
in {
  imports = [
    ./disk-config.nix
    ./hardware.nix
    ../../modules/base.nix
    ../../modules/gateway-backbone.nix
    ../../modules/gateway-bgp.nix
    ../../modules/rosenpass.nix
    ../../modules/site-link.nix
  ];

  fplnet.site = "minerva";

  # The services network has no other IPv4 router
  boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = 1;

  networking = {
    hostName = "gw1-fbg1";

    # SSH from Athena only. The LAN reaches the LoadBalancer IPs, the internet the site anycast services.
    firewall = {
      allowedTCPPorts = lib.mkForce [];
      interfaces.${host.uplink.interface}.allowedTCPPorts = [22];
      filterForward = true;
      extraForwardRules =
        ''
          iifname "services" oifname "wg-er1-*" ip6 saddr { ${services.ipv6Network}, ${minerva.cluster.podNetwork} } accept
          iifname "${host.uplink.interface}" oifname "services" ip saddr ${minerva.network} ip daddr ${services.loadBalancers} accept
        ''
        + lib.optionalString (anycastTcp != []) ''
          iifname "wg-er1-*" oifname "services" ip6 daddr . tcp dport { ${lib.concatStringsSep ", " anycastTcp} } accept
        ''
        + lib.optionalString (proxyPorts != []) ''
          iifname "wg-er1-*" oifname "services" ip6 saddr ${fplnet.prefixes.edges} ip6 daddr . tcp dport { ${lib.concatStringsSep ", " proxyPorts} } accept
        '';
    };

    nftables.tables.mss-clamp = {
      family = "ip6";
      content = ''
        chain forward {
          type filter hook forward priority mangle; policy accept;
          iifname "wg-er1-*" tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360
          oifname "wg-er1-*" tcp flags syn / syn,rst tcp option maxseg size > 1360 tcp option maxseg size set 1360
        }
      '';
    };
  };

  systemd.network = {
    links = {
      "10-uplink" = {
        matchConfig.PermanentMACAddress = host.uplink.mac;
        linkConfig.Name = host.uplink.interface;
      };
      "10-services" = {
        matchConfig.PermanentMACAddress = host.interfaces.services.mac;
        linkConfig.Name = "services";
      };
    };

    # Athena is IPv4 only
    networks."10-uplink" = {
      matchConfig.MACAddress = host.uplink.mac;
      address = [host.uplink.v4];
      routes = [
        {Gateway = athena.gateway;}
        {
          Gateway = athena.gateway;
          Table = servicesTable;
        }
      ];
      networkConfig = {
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };

    networks."10-services" = {
      matchConfig.MACAddress = host.interfaces.services.mac;
      address = [host.interfaces.services.v4 host.interfaces.services.v6];
      routingPolicyRules = [
        {
          Family = "ipv4";
          IncomingInterface = "services";
          Table = servicesTable;
          Priority = servicesTable;
        }
      ];
      networkConfig = {
        IPv6AcceptRA = false;
        LinkLocalAddressing = "ipv6";
        ConfigureWithoutCarrier = true;
      };
    };
  };
}
