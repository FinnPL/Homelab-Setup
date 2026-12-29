local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'bgp.tools',
  uid='fplnet-bgptools',
  tags=['fplnet', 'bgp'],
  time='now-7d',
  refresh='5m',
  vars=[
    h.promVar('Vieta'),
  ],
  panels=[
    h.stat(
      'Upstreams',
      [h.q('bgptools_asn_upstreams', instant=false)],
      decimals=0,
      graph=true,
      w=6,
      desc='Distinct ASNs that provide paths to T1 providers (bgptools_asn_upstreams). Updates every 4 hours.',
    ),
    h.stat(
      'Downstreams',
      [h.q('bgptools_asn_downstreams', instant=false)],
      decimals=0,
      graph=true,
      w=6,
      desc='ASNs behind this ASN on paths to T1 providers (bgptools_asn_downstreams).',
    ),
    h.stat(
      'Prefixes visible',
      [h.q('bgptools_asn_prefixes_total', instant=false)],
      decimals=0,
      graph=true,
      w=6,
      desc='Prefixes bgp.tools sees originated by this ASN (bgptools_asn_prefixes_total).',
    ),
    h.stat(
      'Paths seen',
      [h.q('sum(bgptools_asn_prefix_visible)', instant=false)],
      decimals=0,
      graph=true,
      w=6,
      desc='Sum of paths bgp.tools sees over all prefixes (bgptools_asn_prefix_visible).',
    ),
    h.ts(
      'Paths seen per prefix',
      [h.q('bgptools_asn_prefix_visible', '{{prefix}}')],
      unit='none',
      decimals=0,
      step=true,
      desc='Paths bgp.tools sees for each prefix (bgptools_asn_prefix_visible).',
    ),
    h.ts(
      'Raw visibility by upstream',
      [h.q('bgptools_asn_upstream_visible_detail', 'AS{{upstream}}')],
      unit='none',
      decimals=0,
      step=true,
      desc='Collector-side visibility score per upstream (bgptools_asn_upstream_visible_detail). Does not track traffic volume.',
    ),
    h.table(
      'Upstreams per prefix',
      [h.q('bgptools_prefix_upstream_seen == 1')],
      desc='Upstream ASNs bgp.tools sees for each prefix (bgptools_prefix_upstream_seen). Updates every 4 hours.',
      transform=[
        h.organize(exclude=['Time', 'Value', '__name__', 'asn', 'instance', 'job'], rename={ prefix: 'Prefix', upstream: 'Upstream AS' }),
      ],
    ),
  ],
)
