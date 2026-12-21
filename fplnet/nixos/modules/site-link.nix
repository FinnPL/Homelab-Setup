# Management link between the two sites Athena vlan. (edges only see encrypted packets.)
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) fplnet minerva vieta;
  port = 51840;
  uplink = fplnet.routers.${config.networking.hostName}.uplink.interface;
  nas = minerva.hosts.nas.ipv4;
  apollo = vieta.hosts.apollo.ipv4;

  sites = {
    vieta = {
      peer = fplnet.routers.gw1-fbg1;
      remote = nas;
      forward = ''iifname "site-link" oifname "${uplink}" ip saddr ${nas} ip daddr ${apollo} tcp dport 22 accept'';
    };
    minerva = {
      peer = fplnet.routers.gw1-aah1;
      remote = apollo;
      forward = ''iifname "${uplink}" oifname "site-link" ip saddr ${nas} ip daddr ${apollo} tcp dport 22 accept'';
    };
  };
  site = sites.${config.fplnet.site};
in {
  boot.kernel.sysctl."net.ipv4.conf.all.forwarding" = lib.mkDefault 1;

  systemd.network = {
    netdevs."50-site-link" = {
      netdevConfig = {
        Kind = "wireguard";
        Name = "site-link";
        # The backbone's 1420 minus WireGuard over IPv6
        MTUBytes = "1340";
      };
      wireguardConfig = {
        PrivateKeyFile = "/var/lib/wireguard/backbone.key";
        ListenPort = port;
      };
      wireguardPeers = [
        {
          PublicKey = site.peer.wireguard;
          Endpoint = "[${site.peer.loopback}]:${toString port}";
          AllowedIPs = ["${site.remote}/32"];
        }
      ];
    };
    networks."50-site-link" = {
      matchConfig.Name = "site-link";
      routes = [{Destination = "${site.remote}/32";}];
      networkConfig = {
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };
  };

  networking = {
    firewall = {
      extraInputRules = ''
        iifname "wg-er1-*" ip6 saddr ${fplnet.prefixes.aggregate} udp dport ${toString port} accept
      '';
      extraForwardRules = site.forward;
    };

    nftables.tables.site-link = {
      family = "ip";
      content = ''
        chain forward {
          type filter hook forward priority mangle; policy accept;
          oifname "site-link" tcp flags syn / syn,rst tcp option maxseg size set rt mtu
          iifname "site-link" tcp flags syn / syn,rst tcp option maxseg size set 1300
        }
        chain postrouting {
          type nat hook postrouting priority srcnat; policy accept;
          iifname "site-link" oifname "${uplink}" masquerade
        }
      '';
    };
  };
}
