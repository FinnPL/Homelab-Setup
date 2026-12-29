local h = import '../lib/homelab.libsonnet';

local node(metric, match='') = '%s{job="fplnet-node", router=~"$router"%s}' % [metric, match];
local rootFree = '%s / %s' % [node('node_filesystem_avail_bytes', ', mountpoint="/"'), node('node_filesystem_size_bytes', ', mountpoint="/"')];
local inodesFree = '%s / %s' % [node('node_filesystem_files_free', ', mountpoint="/"'), node('node_filesystem_files', ', mountpoint="/"')];
local memUsed = '1 - %s / %s' % [node('node_memory_MemAvailable_bytes'), node('node_memory_MemTotal_bytes')];

h.dashboard(
  'Routers',
  uid='fplnet-routers',
  tags=['fplnet'],
  vars=[
    h.promVar('Vieta'),
    h.queryVar('router', 'label_values(up{job="fplnet-node"}, router)', label='Router', allValue='.*'),
  ],
  panels=[
    h.stat(
      'Routers scraped',
      [h.q('sum(up{job="fplnet-node", router=~"$router"})')],
      decimals=0,
      w=4,
      desc='Routers whose node_exporter answers',
    ),
    h.stat(
      'BGP sessions up',
      [
        h.q('count(max by (router, name) (bird_protocol_up{job="fplnet-bird", proto="BGP", router=~"$router"}) == 1) or vector(0)'),
      ],
      decimals=0,
      w=4,
      desc='BGP sessions in state Established',
    ),
    h.stat(
      'BGP sessions down',
      [
        h.q('count(max by (router, name) (bird_protocol_up{job="fplnet-bird", proto="BGP", router=~"$router"}) == 0) or vector(0)'),
      ],
      decimals=0,
      w=4,
      desc='BGP sessions not in state Established',
      steps=['text', 1, 'orange'],
    ),
    h.stat(
      'Targets with loss',
      [
        h.q('count((1 - sum by (router, target) (rate(smokeping_response_duration_seconds_count{job="fplnet-smokeping", router=~"$router"}[10m])) / (sum by (router, target) (rate(smokeping_requests_total{job="fplnet-smokeping", router=~"$router"}[10m])) > 0.1)) > 0.01) or vector(0)'),
      ],
      decimals=0,
      w=4,
      desc='Ping targets with more than 1% loss over 10 minutes',
      steps=['text', 1, 'orange'],
    ),
    h.stat(
      'Failed units',
      [h.q('sum(%s) or vector(0)' % node('node_systemd_unit_state', ', state="failed"'))],
      decimals=0,
      desc='systemd units in state failed',
      steps=['text', 1, 'red'],
    ),
    h.stat(
      'Lowest root free',
      [
        h.q('bottomk(1, label_replace(%s, "kind", "space", "", "") or label_replace(%s, "kind", "inodes", "", ""))' % [rootFree, inodesFree], '{{router}} {{kind}}'),
      ],
      unit='percentunit',
      decimals=0,
      text='value_and_name',
      desc='Free space or free inodes, whichever is lower, on the fullest root filesystem. It also holds the Nix store, whose many small files use up inodes before space.',
      steps=['red', 0.15, 'orange', 0.25, 'text'],
    ),
    h.table(
      'BGP sessions',
      [
        h.q('max by (router, name, state) (bird_protocol_up{job="fplnet-bird", proto="BGP", router=~"$router"})'),
      ],
      sort=['router', false],
      desc='State of every BGP session per router',
      overrides=[
        h.byName('Value', { displayName: 'Up', mappings: h.valueMap([['0', 'down'], ['1', 'up']]) }),
      ],
      transform=[
        h.organize(exclude=['Time'], rename={ name: 'Session' }, order=['router', 'name', 'state', 'Value']),
      ],
    ),
    h.ts(
      'Median RTT per router and target',
      [
        h.q('histogram_quantile(0.5, sum by (le, router, target) (rate(smokeping_response_duration_seconds_bucket{job="fplnet-smokeping", router=~"$router"}[$__rate_interval])))', '{{router}} → {{target}}'),
      ],
      unit='s',
      log=10,
      legend='table',
      calcs=['mean', 'max', 'lastNotNull'],
      placement='right',
      w=24,
      h=9,
      desc='Median ICMPv6 round-trip time from each router to each ping target',
    ),
    h.ts(
      'Packet loss per router and target',
      [
        h.q('clamp_min(1 - sum by (router, target) (rate(smokeping_response_duration_seconds_count{job="fplnet-smokeping", router=~"$router"}[$__rate_interval])) / (sum by (router, target) (rate(smokeping_requests_total{job="fplnet-smokeping", router=~"$router"}[$__rate_interval])) > 0.1), 0)', '{{router}} → {{target}}'),
      ],
      unit='percentunit',
      decimals=1,
      legend='table',
      calcs=['mean', 'max', 'lastNotNull'],
      placement='right',
      w=24,
      h=9,
      desc='Share of pings without reply. A reply counted in a later scrape than its request would push this below 0, so it is clamped there.',
    ),
    h.ts(
      'Received per interface',
      [
        h.q('8 * rate(node_network_receive_bytes_total{job="fplnet-node", router=~"$router", device!~"lo"}[$__rate_interval])', '{{router}} {{device}}'),
      ],
      unit='bps',
      legend='table',
      calcs=['mean', 'max', 'lastNotNull'],
      placement='right',
      w=24,
      h=9,
      desc='Received bits per second per router and interface',
    ),
    h.ts(
      'Sent per interface',
      [
        h.q('8 * rate(node_network_transmit_bytes_total{job="fplnet-node", router=~"$router", device!~"lo"}[$__rate_interval])', '{{router}} {{device}}'),
      ],
      unit='bps',
      legend='table',
      calcs=['mean', 'max', 'lastNotNull'],
      placement='right',
      w=24,
      h=9,
      desc='Sent bits per second per router and interface',
    ),
    h.row('System'),
    h.table(
      'Routers',
      [
        h.q('max by (router) (time() - %s)' % node('node_boot_time_seconds')),
        h.q('1 - avg by (router) (rate(%s[5m]))' % node('node_cpu_seconds_total', ', mode="idle"')),
        h.q('max by (router) (%s)' % memUsed),
        h.q('max by (router) (%s)' % node('node_memory_MemTotal_bytes')),
        h.q('max by (router) (%s)' % rootFree),
        h.q('max by (router) (%s)' % node('node_filesystem_size_bytes', ', mountpoint="/"')),
        h.q('sum by (router) (%s)' % node('node_systemd_unit_state', ', state="failed"')),
        h.q('max by (router) (%s / %s)' % [node('node_nf_conntrack_entries'), node('node_nf_conntrack_entries_limit')]),
        h.q('max by (router) (%s)' % inodesFree),
      ],
      sort=['Router', false],
      h=7,
      desc='CPU is the 5-minute average; Conntrack is the share of the connection tracking table in use',
      overrides=[
        h.byName('Uptime', { unit: 's', decimals: 0 }),
        h.byName('CPU', { unit: 'percentunit', decimals: 0 }),
        h.byName('Memory used', { unit: 'percentunit', decimals: 0, thresholds: h.thresholds(['text', 0.8, 'orange', 0.9, 'red']), 'custom.cellOptions': { type: 'color-text' } }),
        h.byName('Memory', { unit: 'bytes', decimals: 1 }),
        h.byName('Root free', { unit: 'percentunit', decimals: 0, thresholds: h.thresholds(['red', 0.15, 'orange', 0.25, 'text']), 'custom.cellOptions': { type: 'color-text' } }),
        h.byName('Root size', { unit: 'bytes', decimals: 1 }),
        h.byName('Failed units', { decimals: 0, thresholds: h.thresholds(['text', 1, 'red']), 'custom.cellOptions': { type: 'color-text' } }),
        h.byName('Conntrack', { unit: 'percentunit', decimals: 1 }),
        h.byName('Inodes free', { unit: 'percentunit', decimals: 0, thresholds: h.thresholds(['red', 0.15, 'orange', 0.25, 'text']), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.merge(),
        h.organize(
          exclude=['Time'],
          rename={ router: 'Router', 'Value #A': 'Uptime', 'Value #B': 'CPU', 'Value #C': 'Memory used', 'Value #D': 'Memory', 'Value #E': 'Root free', 'Value #F': 'Root size', 'Value #G': 'Failed units', 'Value #H': 'Conntrack', 'Value #I': 'Inodes free' },
          order=['router', 'Value #A', 'Value #B', 'Value #C', 'Value #D', 'Value #E', 'Value #I', 'Value #F', 'Value #G', 'Value #H'],
        ),
      ],
    ),
    h.ts(
      'Root space free',
      [h.q(rootFree, '{{router}}')],
      unit='percentunit',
      min=0,
      max=1,
      thresholdStyle='line+area',
      steps=['red', 0.15, 'transparent'],
      desc='Drops after each deployment and recovers when the Nix garbage collector runs',
      w=8,
    ),
    h.ts(
      'Root inodes free',
      [h.q(inodesFree, '{{router}}')],
      unit='percentunit',
      min=0,
      max=1,
      thresholdStyle='line+area',
      steps=['red', 0.15, 'transparent'],
      desc='FplnetInodesLow fires below 15 %',
      w=8,
    ),
    h.ts(
      'Memory used',
      [h.q(memUsed, '{{router}}')],
      unit='percentunit',
      min=0,
      max=1,
      w=8,
    ),
  ],
)
