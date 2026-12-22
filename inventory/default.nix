# The inventory as the NixOS flakes read it (import ../../inventory).
let
  read = file: (builtins.fromJSON (builtins.readFile file)).inventory;
  inherit (read ./fplnet.json) fplnet;
  inherit (read ./vieta.json) vieta;
in
  read ./fplnet.json
  // read ./vieta.json
  // read ./minerva.json
  // {
    # The YubiKeys' root logins
    adminKeys = builtins.filter (l: builtins.isString l && l != "" && builtins.substring 0 1 l != "#") (builtins.split "\n" (builtins.readFile ./trust/admin-keys.pub));

    # Interface addresses carry their prefix length: "194.28.99.178/27" -> "194.28.99.178".
    address = cidr: builtins.head (builtins.split "/" cidr);

    # The site services a site's gateway forwards: those on the site anycast and those in the site's own prefix
    siteServicesAt = site: let
      stem = prefix: builtins.head (builtins.split "::/" prefix) + ":";
      within = prefix: address: builtins.substring 0 (builtins.stringLength (stem prefix)) address == stem prefix;
      own = (read ./${site}.json).${site}.prefix;
    in
      builtins.listToAttrs (map (name: {
          inherit name;
          value = fplnet.siteServices.${name};
        }) (builtins.filter (name: let
          a = fplnet.siteServices.${name}.address;
        in
          within fplnet.prefixes.siteAnycast a || within own a) (builtins.attrNames fplnet.siteServices)));

    # A host's site service also answers on IPv4 andevery edge translates it
    hostServicesV4 = map (name: let
      s = fplnet.siteServices.${name};
    in {
      inherit (s) address host;
      lanIpv4 = vieta.hosts.${s.host}.ipv4;
      udp = s.udp or [];
    }) (builtins.filter (name: fplnet.siteServices.${name} ? host) (builtins.attrNames fplnet.siteServices));
  }
