local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'Cilium dataplane',
  uid='homelab-cilium',
  tags=['clusters', 'cilium'],
  time='now-6h',
  vars=[
    h.siteVar(),
    h.promVar(),
    h.queryVar('node', 'label_values(cilium_version, node)', label='Node', allValue='.*'),
  ],
  panels=[
    h.row('Health'),
    h.stat(
      'Agents up',
      [h.q('sum(up{job="cilium-agent"})')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Policy drops (1h)',
      [h.q('round(sum(increase(cilium_drop_count_total{reason="Policy denied", node=~"$node"}[1h])))')],
      decimals=0,
      color='none',
      desc='Packets, counted by the Cilium agents',
    ),
    h.stat(
      'Endpoints not ready',
      [
        h.q('sum(clamp_min(sum by (node) (cilium_endpoint{node=~"$node"}) - sum by (node) (cilium_endpoint_state{endpoint_state="ready", node=~"$node"}), 0)) or vector(0)'),
      ],
      steps=['green', 1, 'orange'],
      desc='Endpoints the agents manage minus those ready. Not the sum of the other states: each agent keeps one endpoint counted as restoring after it starts.',
    ),
    h.stat(
      'Failing controllers',
      [h.q('sum(cilium_controllers_failing{node=~"$node"})')],
      steps=['green', 1, 'orange'],
    ),
    h.stat(
      'BGP sessions up',
      [h.q('sum(cilium_bgp_control_plane_session_state{node=~"$node"})')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Fullest BPF map',
      [h.q('max(cilium_bpf_map_pressure{node=~"$node"})')],
      unit='percentunit',
      decimals=0,
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.row('Drops'),
    h.ts(
      'Drops by reason',
      [
        h.q('60 * sum by (reason) (rate(cilium_drop_count_total{node=~"$node"}[$__rate_interval]))', '{{reason}}'),
      ],
      unit='count:p/min',
    ),
    h.ts(
      'Drops per node',
      [
        h.q('60 * sum by (node) (rate(cilium_drop_count_total{node=~"$node"}[$__rate_interval]))', '{{node}}'),
      ],
      unit='count:p/min',
    ),
    h.ts(
      'Policy drops, source to destination',
      [
        h.q('60 * topk(8, sum by (source, destination) (rate(hubble_drop_total{reason="POLICY_DENIED", node=~"$node"}[$__rate_interval])))', '{{source}} → {{destination}}'),
      ],
      unit='count:p/min',
      h=10,
      desc='Namespace, or the reserved identity (world, host, remote-node, ingress) when there is none. Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.',
    ),
    h.table(
      'Policy drops per flow (1h)',
      [
        h.q('sort_desc(sum by (source, destination, protocol) (round(increase(hubble_drop_total{reason="POLICY_DENIED", node=~"$node"}[1h]))) > 0)'),
      ],
      sort=['Packets', true],
      w=12,
      h=10,
      desc='Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.',
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ source: 'Source', destination: 'Destination', protocol: 'Protocol', Value: 'Packets' }, order=['source', 'destination', 'protocol']),
      ],
    ),
    h.row("BGP to the site's gateway"),
    h.table(
      'Sessions',
      [
        h.q('max by (node, neighbor) (cilium_bgp_control_plane_session_state{node=~"$node"})'),
        h.q('sum by (node, neighbor) (cilium_bgp_control_plane_advertised_routes{node=~"$node"})'),
        h.q('sum by (node, neighbor) (cilium_bgp_control_plane_received_routes{node=~"$node"})'),
      ],
      w=12,
      overrides=[
        h.byName('State', { mappings: h.upDown(), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ 'Value #A': 'State', 'Value #B': 'Advertised', 'Value #C': 'Received' }, order=['node', 'neighbor', 'Value #A', 'Value #B', 'Value #C']),
      ],
    ),
    h.ts(
      'Advertised routes per node',
      [
        h.q('sum by (node) (cilium_bgp_control_plane_advertised_routes{node=~"$node"})', '{{node}}'),
      ],
      unit='none',
      decimals=0,
    ),
    h.row('Agents'),
    h.ts(
      'Endpoint regenerations',
      [
        h.q('sum by (outcome) (rate(cilium_endpoint_regenerations_total{node=~"$node"}[$__rate_interval]))', '{{outcome}}'),
      ],
      unit='ops',
      w=8,
    ),
    h.ts(
      'Agent memory',
      [
        h.q('max by (node) (container_memory_working_set_bytes{namespace="kube-system", container="cilium-agent"} * on (pod) group_left (node) kube_pod_info{namespace="kube-system", node=~"$node"})', '{{node}}'),
      ],
      unit='bytes',
      w=8,
    ),
    h.ts(
      'BPF map pressure',
      [
        h.q('topk(5, max by (map_name) (cilium_bpf_map_pressure{node=~"$node"}))', '{{map_name}}'),
      ],
      unit='percentunit',
      w=8,
    ),
  ],
)
