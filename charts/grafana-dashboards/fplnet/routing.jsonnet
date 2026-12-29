local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'Routing',
  uid='fplnet-routing',
  tags=['fplnet', 'bgp'],
  vars=[
    h.promVar('Vieta'),
    h.queryVar('router', 'label_values(up{job="fplnet-node"}, router)', label='Router', allValue='.*'),
  ],
  panels=[
    h.row('BGP sessions'),
    h.timeline(
      'Sessions',
      [
        h.q('max by (router, name) (bird_protocol_up{job="fplnet-bird", proto="BGP", router=~"$router"})', '{{router}} {{name}}'),
      ],
      w=24,
      h=22,
      mappings=h.upDown(),
      steps=['red', 1, 'green'],
    ),
    h.table(
      'Prefixes per session',
      [
        h.q('max by (router, name) (bird_protocol_prefix_import_count{job="fplnet-bird", proto="BGP", router=~"$router"})'),
        h.q('max by (router, name) (bird_protocol_prefix_filter_count{job="fplnet-bird", proto="BGP", router=~"$router"})'),
        h.q('max by (router, name) (bird_protocol_prefix_preferred_count{job="fplnet-bird", proto="BGP", router=~"$router"})'),
        h.q('max by (router, name) (bird_protocol_prefix_export_count{job="fplnet-bird", proto="BGP", router=~"$router"})'),
      ],
      sort=['Imported', true],
      h=10,
      transform=[
        h.merge(),
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ router: 'Router', name: 'Session', 'Value #A': 'Imported', 'Value #B': 'Filtered', 'Value #C': 'Best', 'Value #D': 'Exported' }, order=['router', 'name']),
      ],
    ),
    h.ts(
      'Route updates received per router',
      [
        h.q('sum by (router) (rate(bird_protocol_changes_update_import_receive_count{job="fplnet-bird", proto="BGP", router=~"$router"}[$__rate_interval]))', '{{router}}'),
      ],
      unit='ops',
      w=24,
    ),
    h.row('Anycast and BFD'),
    h.timeline(
      'Anycast announcements',
      [
        h.q('max by (router, name) (bird_protocol_up{job="fplnet-bird", name=~"anycast_f9[12]", router=~"$router"})', '{{router}} {{name}}'),
      ],
      h=11,
      mappings=h.upDown('announced', 'withdrawn'),
      steps=['red', 1, 'green'],
    ),
    h.timeline(
      'BFD',
      [
        h.q('max by (router, interface) (bird_bfd_session_up{job="fplnet-bird", router=~"$router"})', '{{router}} {{interface}}'),
      ],
      h=11,
      mappings=h.upDown(),
      steps=['red', 1, 'green'],
    ),
    h.row('Backbone (WireGuard)'),
    h.ts(
      'Time since last handshake',
      [
        h.q('max by (router, interface) (wireguard_latest_handshake_delay_seconds{job="fplnet-wireguard", router=~"$router"})', '{{router}} {{interface}}'),
      ],
      unit='s',
      desc='WireGuard renews the handshake every 2 minutes while traffic flows',
      h=13,
    ),
    h.ts(
      'Traffic sent per tunnel',
      [
        h.q('sum by (router, interface) (rate(wireguard_sent_bytes_total{job="fplnet-wireguard", router=~"$router"}[$__rate_interval])) * 8', '{{router}} {{interface}}'),
      ],
      unit='bps',
      h=13,
    ),
    h.row('RPKI'),
    h.stat(
      'VRPs',
      [h.q('sum by (router) (routinator_total_vrps{job="fplnet-routinator"})', '{{router}}')],
      decimals=0,
      color='none',
      text='value_and_name',
      w=8,
    ),
    h.stat(
      'Since last validation',
      [
        h.q('max by (router) (routinator_last_update_done{job="fplnet-routinator"})', '{{router}}'),
      ],
      unit='s',
      text='value_and_name',
      w=8,
      steps=['green', 3600, 'red'],
    ),
    h.stat(
      'RTR clients',
      [
        h.q('sum by (router) (routinator_rtr_current_connections{job="fplnet-routinator"})', '{{router}}'),
      ],
      decimals=0,
      color='none',
      text='value_and_name',
      w=8,
    ),
    h.timeline(
      'RTR sessions',
      [
        h.q('max by (router, name) (bird_protocol_up{job="fplnet-bird", proto="RPKI", router=~"$router"})', '{{router}} {{name}}'),
      ],
      w=24,
      h=7,
      mappings=h.upDown(),
      steps=['red', 1, 'green'],
    ),
  ],
)
