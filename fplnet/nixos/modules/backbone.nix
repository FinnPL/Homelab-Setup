# An edge's WireGuard tunnel to every router it shares a link with in inventory/fplnet.json.
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) address;
  inherit (inventory.fplnet) routers links;
  host = config.networking.hostName;

  tunnels = lib.concatMap (key: let
    ends = lib.splitString "/" key;
  in
    lib.optional (lib.elem host ends) (links.${key} // {peer = lib.head (lib.remove host ends);}))
  (lib.attrNames links);

  tunnel = {
    peer,
    port,
    addresses,
    ...
  }: let
    name = "wg-${peer}";
  in {
    netdevs."40-${name}" = {
      netdevConfig = {
        Kind = "wireguard";
        Name = name;
        MTUBytes = "1420";
      };
      wireguardConfig = {
        PrivateKeyFile = "/var/lib/wireguard/backbone.key";
        ListenPort = port;
      };
      wireguardPeers = [
        ({
            PublicKey = routers.${peer}.wireguard;
            AllowedIPs = ["::/0"];
          }
          // lib.optionalAttrs (lib.hasPrefix "er" peer) {
            Endpoint = "${address routers.${peer}.uplink.v4}:${toString port}";
            PersistentKeepalive = 25;
          }
          // config.fplnet.rosenpass.psk peer)
      ];
    };

    networks."40-${name}" = {
      matchConfig.Name = name;
      address = ["${addresses.${host}}/127"];
      networkConfig = {
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    };
  };
in {
  networking.firewall.allowedUDPPorts = lib.sort lib.lessThan (map (t: t.port) tunnels);

  systemd.network = {
    netdevs = lib.mergeAttrsList (map (t: (tunnel t).netdevs) tunnels);
    networks = lib.mergeAttrsList (map (t: (tunnel t).networks) tunnels);
  };
}
