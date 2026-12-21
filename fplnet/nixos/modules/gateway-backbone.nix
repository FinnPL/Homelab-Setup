# A site gateway's tunnels to every edge. A connection that came in through one leaves through it again.
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) address;
  inherit (inventory.fplnet) routers links;
  host = config.networking.hostName;

  tunnel = {
    name,
    publicKey,
    endpoint,
    listenPort,
    address,
    siit,
    table,
  }: {
    inherit name table;
    netdevs."40-${name}" = {
      netdevConfig = {
        Kind = "wireguard";
        Name = name;
        MTUBytes = "1420";
      };
      wireguardConfig = {
        PrivateKeyFile = "/var/lib/wireguard/backbone.key";
        ListenPort = listenPort;
      };
      wireguardPeers = [
        ({
            PublicKey = publicKey;
            AllowedIPs = ["::/0"];
            Endpoint = endpoint;
            PersistentKeepalive = 25;
          }
          // config.fplnet.rosenpass.psk (lib.removePrefix "wg-" name))
      ];
    };

    networks."40-${name}" = {
      matchConfig.Name = name;
      address = [address];
      # Replies to IPv4 clients this edge translated (site-nat.nix), and to connections marked as having come in here, go back through it.
      routes = [
        {Destination = siit;}
        {
          Destination = "::/0";
          Table = table;
        }
      ];
      routingPolicyRules = [
        {
          Family = "ipv6";
          FirewallMark = table;
          Table = table;
          Priority = table;
        }
      ];
      networkConfig = {
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };
  };

  # The routing table and connection mark of each edge's tunnel
  tables = {
    er1-dus1 = 1001;
    er1-ams1 = 1002;
    er1-fra1 = 1003;
  };

  edgeTunnel = edge: let
    link = links."${edge}/${host}";
  in
    tunnel {
      name = "wg-${edge}";
      publicKey = routers.${edge}.wireguard;
      endpoint = "${address routers.${edge}.uplink.v4}:${toString link.port}";
      listenPort = link.gatewayPort;
      address = "${link.addresses.${host}}/127";
      inherit (routers.${edge}) siit;
      table = tables.${edge};
    };

  tunnels = map edgeTunnel (lib.sort (a: b: tables.${a} < tables.${b}) (lib.attrNames tables));
  marks = lib.concatMapStringsSep ", " (t: ''"${t.name}" : ${toString t.table}'') tunnels;
in {
  systemd.network = {
    netdevs = lib.mergeAttrsList (map (t: t.netdevs) tunnels);
    networks = lib.mergeAttrsList (map (t: t.networks) tunnels);
  };

  networking.nftables.tables.ingress-return = {
    family = "ip6";
    content = ''
      chain prerouting {
        type filter hook prerouting priority mangle; policy accept;
        iifname "wg-er1-*" ct state new ct mark set iifname map { ${marks} }
        iifname "services" ct direction reply ct mark != 0 meta mark set ct mark
      }
    '';
  };
}
