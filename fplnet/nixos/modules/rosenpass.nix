# Post-quantum PSKs for the backbone links with "rosenpass": true in inventory/fplnet.json.
{
  config,
  inventory,
  lib,
  pkgs,
  ...
}: let
  inherit (inventory) address;
  inherit (inventory.fplnet) routers links rosenpassPort rosenpassGatewayPort;
  host = config.networking.hostName;
  listenPort =
    if lib.hasPrefix "gw" host
    then rosenpassGatewayPort
    else rosenpassPort;

  stateDir = "/var/lib/rosenpass";
  pskDir = "/run/fplnet-rosenpass";
  pskFile = peer: "${pskDir}/${peer}.psk";
  peerKey = peer: "${stateDir}/peers/${peer}.pk";

  # Peers of this host over links that run Rosenpass
  peers = lib.concatMap (key: let
    ends = lib.splitString "/" key;
  in
    lib.optionals ((links.${key}.rosenpass or false) && lib.elem host ends) (lib.remove host ends))
  (lib.attrNames links);
  enable = peers != [];

  endpoint = peer:
    if lib.hasPrefix "gw" peer
    then null
    else "${address routers.${peer}.uplink.v4}:${toString rosenpassPort}";

  pins = pkgs.writeText "rosenpass-keys.sha256" (lib.concatMapStrings (h: "${routers.${h}.rosenpassKey}  ${h}\n") ([host] ++ peers));
in {
  options.fplnet.rosenpass.psk = lib.mkOption {
    type = lib.types.functionTo (lib.types.attrsOf lib.types.str);
    readOnly = true;
    description = "WireGuardPeer settings for the tunnel to a peer: its PresharedKeyFile when the link runs Rosenpass.";
    default = peer: lib.optionalAttrs (lib.elem peer peers) {PresharedKeyFile = pskFile peer;};
  };

  config = lib.mkIf enable {
    assertions = map (h: {
      assertion = routers.${h} ? rosenpassKey;
      message = "${h} runs Rosenpass on a backbone link but has no rosenpassKey in inventory/fplnet.json.";
    }) ([host] ++ peers);

    networking.firewall.allowedUDPPorts = [listenPort];

    users.users.rosenpass = {
      isSystemUser = true;
      group = "systemd-network";
    };

    systemd.tmpfiles.rules = [
      "d ${pskDir} 0770 root systemd-network -"
      "d ${stateDir} 0755 root root -"
      "d ${stateDir}/peers 0755 root root -"
    ];

    systemd.services.rosenpass-psk-seed = {
      description = "Random backbone PSKs until Rosenpass has exchanged";
      wantedBy = ["systemd-networkd.service"];
      before = ["systemd-networkd.service"];
      after = ["systemd-tmpfiles-setup.service"];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0007";
      };
      path = [pkgs.coreutils];
      script =
        lib.concatMapStrings (peer: ''
          f=${pskFile peer}
          if [ ! -s "$f" ]; then
            head -c 32 /dev/urandom | base64 > "$f.new"
            chgrp systemd-network "$f.new"
            mv "$f.new" "$f"
          fi
        '')
        peers;
    };

    services.rosenpass = {
      enable = true;
      settings = {
        secret_key = "${stateDir}/secret.key";
        public_key = "${stateDir}/public.key";
        listen = ["0.0.0.0:${toString listenPort}"];
        peers =
          map (peer: {
            public_key = peerKey peer;
            endpoint = endpoint peer;
            device = "wg-${peer}";
            peer = routers.${peer}.wireguard;
            key_out = pskFile peer;
          })
          peers;
      };
    };

    systemd.services.rosenpass = {
      after = ["rosenpass-psk-seed.service"];
      requires = ["rosenpass-psk-seed.service"];
      preStart = ''
        cd ${stateDir}
        while read -r sum name; do
          [ "$name" = ${host} ] && file=public.key || file=peers/$name.pk
          echo "$sum  $file"
        done < ${pins} | sha256sum --check --strict --quiet
      '';
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        Group = lib.mkForce "systemd-network";
        UMask = "0007";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}
