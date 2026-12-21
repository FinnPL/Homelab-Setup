# A site gateway's BGP: iBGP to every edge, and to the site's Talos nodes once it has a cluster.
{
  config,
  inventory,
  lib,
  ...
}: let
  inherit (inventory) address fplnet;
  inherit (fplnet) prefixes routers links;
  name = config.networking.hostName;
  host = routers.${name};
  site = inventory.${config.fplnet.site};
  cluster = site.cluster or null;
  dus1 = links."er1-dus1/${name}".addresses;
  ams1 = links."er1-ams1/${name}".addresses;
  fra1 = links."er1-fra1/${name}".addresses;

  # Talos nodes by the last octet of their Athena IPv4 address, which is also the host part of
  # their IPv6 address in the services VLAN, <services /64>::<octet> (talos-patches.tf).
  k8sNodes = lib.mapAttrs' (_: h: lib.nameValuePair (lib.last (lib.splitString "." h.ipv4)) h.k8sNode) (lib.filterAttrs (_: h: h ? k8sNode) site.hosts);
  nodeAddress = octet: "${lib.removeSuffix "/64" site.vlans.services.ipv6Network}${octet}";

  # A node may announce its pod /64 and LoadBalancer /128s from the site's public pool and the f92 site anycast.
  k8sSessions = lib.concatStrings (lib.mapAttrsToList (octet: node: ''
      protocol bgp k8s_svc_${octet} from k8s_svc {
        description "${node}";
        neighbor ${nodeAddress octet} as K8S_AS;
        ipv6 {
          import where net ~ [ ${cluster.podNetwork}{64,64}, ${cluster.publicServicePool}{128,128}, ${prefixes.siteAnycast}{128,128} ];
          import limit 32 action block;
          export none;
        };
      }
    '')
    k8sNodes);

  k8sTemplate = ''
    # Cilium on each Talos node, over the services VLAN. Cilium only dials out, so gw1 waits.
    template bgp k8s_svc {
      local ${address host.interfaces.services.v6} as OWN_AS;
      direct;
      passive on;
      hold time 9;
      keepalive time 3;
      graceful restart on;
    }
  '';
in {
  options.fplnet.site = lib.mkOption {
    type = lib.types.enum ["vieta" "minerva"];
    description = "The site this gateway routes, by its name in inventory/.";
  };

  config = {
    services.bird = {
      enable = true;
      config = ''
        router id ${address host.uplink.v4};

        define OWN_AS = ${toString fplnet.asn};${lib.optionalString (cluster != null) "\ndefine K8S_AS = ${toString cluster.asn};"}

        protocol device {}

        protocol static loopback {
          ipv6;
          route ${host.loopback}/128 unreachable;
        }

        protocol static ${config.fplnet.site} {
          ipv6;
          route ${site.prefix} unreachable;
        }

        # Edge loopbacks, the default route and the cluster's routes reach the kernel.
        # The cluster's routes stay here: the edges only get the /48.
        # Over the edges the router sends from its loopback, which stays valid when another edge takes over (site-link.nix).
        filter to_kernel {
          if proto ~ "k8s_*" then accept;
          if !(proto ~ "ibgp_*") then reject;
          krt_prefsrc = ${host.loopback};
          accept;
        }

        protocol kernel {
          ipv6 {
            import none;
            export filter to_kernel;
          };
        }

        protocol bfd {
          interface "wg-er1-*" {
            min rx interval 300 ms;
            min tx interval 300 ms;
            multiplier 5;
          };
        }

        # Default via er1-fra1 (~5 ms), then er1-dus1 (~20 ms), then er1-ams1 (~25 ms).
        filter from_edge {
          if !(net = ${routers.er1-dus1.loopback}/128 || net = ${routers.er1-ams1.loopback}/128 || net = ${routers.er1-fra1.loopback}/128 || net = ::/0) then reject;
          if proto = "ibgp_fra1" then bgp_local_pref = 200;
          if proto = "ibgp_dus1" then bgp_local_pref = 150;
          accept;
        }

        template bgp edge {
          direct;
          bfd on;
          ipv6 {
            next hop self;
            import filter from_edge;
            export where proto = "loopback" || proto = "${config.fplnet.site}" || (proto ~ "k8s_*" && net ~ [ ${prefixes.siteAnycast}{128,128} ]);
          };
        }

        protocol bgp ibgp_dus1 from edge {
          description "er1-dus1";
          local ${dus1.${name}} as OWN_AS;
          neighbor ${dus1.er1-dus1} as OWN_AS;
        }

        protocol bgp ibgp_ams1 from edge {
          description "er1-ams1";
          local ${ams1.${name}} as OWN_AS;
          neighbor ${ams1.er1-ams1} as OWN_AS;
        }

        protocol bgp ibgp_fra1 from edge {
          description "er1-fra1";
          local ${fra1.${name}} as OWN_AS;
          neighbor ${fra1.er1-fra1} as OWN_AS;
        }

        ${lib.optionalString (cluster != null) (k8sTemplate + "\n" + k8sSessions)}
      '';
    };

    networking.firewall.extraInputRules =
      ''
        iifname "wg-er1-dus1" ip6 saddr ${dus1.er1-dus1} tcp dport 179 accept
        iifname "wg-er1-dus1" ip6 saddr ${dus1.er1-dus1} udp dport 3784 accept
        iifname "wg-er1-ams1" ip6 saddr ${ams1.er1-ams1} tcp dport 179 accept
        iifname "wg-er1-ams1" ip6 saddr ${ams1.er1-ams1} udp dport 3784 accept
        iifname "wg-er1-fra1" ip6 saddr ${fra1.er1-fra1} tcp dport 179 accept
        iifname "wg-er1-fra1" ip6 saddr ${fra1.er1-fra1} udp dport 3784 accept
      ''
      + lib.optionalString (k8sNodes != {}) ''
        iifname "services" ip6 saddr { ${lib.concatMapStringsSep ", " nodeAddress (lib.attrNames k8sNodes)} } tcp dport 179 accept
      '';

    systemd.network.networks."05-lo" = {
      matchConfig.Name = "lo";
      address = ["${host.loopback}/128"];
      routes = [
        {
          Destination = site.prefix;
          Type = "unreachable";
        }
      ];
    };
  };
}
