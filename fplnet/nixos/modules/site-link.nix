# Management link between the two sites Athena vlan. (edges only see encrypted packets.)
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) fplnet;
  port = 51840;
  uplink = fplnet.routers.${config.networking.hostName}.uplink.interface;
  local = config.fplnet.site;
  peer =
    fplnet.routers.${
      if local == "vieta"
      then "gw1-fbg1"
      else "gw1-aah1"
    };
  host = site: name: inventory.${site}.hosts.${name}.ipv4;

  # What may cross. The receiving gateway masquerades, so the target needs no route back but the source needs a route to the link via its gw1.
  flows =
    [
      # The NAS pulls backups from Apollo
      {
        from = "minerva";
        src = host "minerva" "nas";
        dst = host "vieta" "apollo";
        dport = 22;
      }
    ]
    # Grafana and Gatus reading the other site's Prometheus and Loki: from every Talos node, as they may run on any.
    # One flow per node and NodePort
    ++ lib.concatMap (from: let
      to =
        if from == "vieta"
        then "minerva"
        else "vieta";
      far = inventory.${to};
      nodes = lib.attrNames (lib.filterAttrs (_: h: h ? k8sNode) inventory.${from}.hosts);
    in
      lib.concatMap (node:
        map (svc: {
          inherit from;
          src = host from node;
          dst = host to far.${svc}.host;
          dport = far.${svc}.nodePort;
        }) (lib.filter (svc: far.${svc}.nodePort or null != null) ["prometheus" "loki"]))
      nodes)
    ["vieta" "minerva"];

  # The far end's addresses, routed into the link
  remotes = lib.unique (map (f:
    if f.from == local
    then f.dst
    else f.src)
  flows);
  forward = lib.concatMapStringsSep "\n" (f:
    if f.from == local
    then ''iifname "${uplink}" oifname "site-link" ip saddr ${f.src} ip daddr ${f.dst} tcp dport ${toString f.dport} accept''
    else ''iifname "site-link" oifname "${uplink}" ip saddr ${f.src} ip daddr ${f.dst} tcp dport ${toString f.dport} accept'')
  flows;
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
          PublicKey = peer.wireguard;
          Endpoint = "[${peer.loopback}]:${toString port}";
          AllowedIPs = map (a: "${a}/32") remotes;
        }
      ];
    };
    networks."50-site-link" = {
      matchConfig.Name = "site-link";
      routes = map (a: {Destination = "${a}/32";}) remotes;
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
      extraForwardRules = forward;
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
