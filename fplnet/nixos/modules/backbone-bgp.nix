# An edge's iBGP sessions over its backbone tunnels (modules/backbone.nix), one per link in inventory/fplnet.json.
# The edges hand each other the routes they have straight from gw1-site, at a lower preference
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) vieta minerva;
  inherit (inventory.fplnet) routers links prefixes;
  host = config.networking.hostName;

  short = name:
    if lib.hasPrefix "er1-" name
    then lib.removePrefix "er1-" name
    else lib.replaceStrings ["-"] ["_"] name;

  peers = lib.concatMap (key: let
    ends = lib.splitString "/" key;
  in
    lib.optional (lib.elem host ends) {
      peer = lib.head (lib.remove host ends);
      inherit (links.${key}) addresses;
    })
  (lib.attrNames links);

  # What an edge takes from each gateway.
  gatewayRoutes = {
    gw1-aah1 = "net = ${vieta.prefix} || net ~ [ ${prefixes.siteAnycast}{128,128} ]";
    gw1-fbg1 = "net = ${minerva.prefix} || net ~ [ ${prefixes.siteAnycast}{128,128} ]";
  };
  nearestGateway = {
    er1-fra1 = "gw1-fbg1";
    er1-dus1 = "gw1-aah1";
    er1-ams1 = "gw1-aah1";
  };
  siteRoutes = lib.concatStringsSep " || " (lib.attrValues gatewayRoutes);
  otherEdges = lib.filter (n: lib.hasPrefix "er" n && n != host) (lib.attrNames routers);

  session = {
    peer,
    addresses,
  }: let
    gw = lib.hasPrefix "gw" peer;
    channel =
      if gw
      then [
        "import filter { if !(net = ${routers.${peer}.loopback}/128 || ${gatewayRoutes.${peer}}) then reject; ${lib.optionalString (nearestGateway.${host} == peer) "if net ~ [ ${prefixes.siteAnycast}{128,128} ] then bgp_local_pref = 150; "}accept; };"
        ''export where proto = "loopback" || proto = "default_v6";''
      ]
      else [
        "import filter from_edge;"
        ''export where proto = "loopback" || proto = "own_v6" || (proto ~ "ibgp_gw1_*" && (${siteRoutes}));''
      ];
  in
    lib.concatStringsSep "\n" (
      [
        "protocol bgp ibgp_${short peer} {"
        "  description \"${peer}\";"
        "  local ${addresses.${host}} as OWN_AS;"
        "  neighbor ${addresses.${peer}} as OWN_AS;"
        "  direct;"
        "  bfd on;"
      ]
      ++ lib.optional gw "  rr client;"
      ++ ["  ipv6 {" "    next hop self;"]
      ++ map (l: "    ${l}") channel
      ++ ["  };" "}" "" ""]
    );
in {
  services.bird.config = lib.mkMerge [
    (lib.mkOrder 800 ''
      # A site's /48 leaves an edge only while that edge has it straight from a site gateway.
      function site_route_ok() -> bool {
        if net = ${vieta.prefix} || net = ${minerva.prefix} then return proto ~ "ibgp_gw1_*";
        return true;
      }

      # Another edge's loopback and /48, and the routes it has from the gateways as a fallback below our own.
      filter from_edge {
        if ${siteRoutes} then {
          bgp_local_pref = 50;
          accept;
        }
        if net ~ [ ${lib.concatMapStringsSep ", " (n: "${routers.${n}.loopback}/128, ${routers.${n}.prefix}") otherEdges} ] then accept;
        reject;
      }
    '')
    (lib.mkOrder 1100 (lib.concatMapStrings session peers))
  ];
}
