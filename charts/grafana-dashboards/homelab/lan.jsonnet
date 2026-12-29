local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'LAN and site link',
  uid='homelab-lan',
  tags=['homelab', 'unifi', 'wireguard'],
  vars=[
    h.promVar('Vieta'),
    h.queryVar('gateway', 'query_result(max by (name, source) (unpoller_device_wan_status))', label='Gateway', allValue='.+', regex='/name="(?<text>[^"]+)".*source="(?<value>[^"]+)"/', refresh=1),
  ],
  panels=[
    h.row('UniFi'),
    h.stat(
      'Wi-Fi clients',
      [h.q('sum(unpoller_device_radio_stations{source=~"$gateway"})')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Devices',
      [h.q('count(unpoller_device_info{source=~"$gateway"})')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Devices disconnected',
      [h.q('sum(unpoller_site_disconnected{source=~"$gateway", subsystem=~"lan|wlan"})')],
      steps=['green', 1, 'orange'],
    ),
    h.stat(
      'Firmware updates',
      [h.q('sum(unpoller_device_upgradable{source=~"$gateway"})')],
      steps=['green', 1, 'orange'],
    ),
    h.stat(
      'WAN',
      [
        h.q('max by (name) (unpoller_device_wan_status{source=~"$gateway", wan_networkgroup="WAN"})', '{{name}}'),
      ],
      text='value_and_name',
      w=8,
      mappings=h.upDown('online', 'down'),
    ),
    h.ts(
      'WAN throughput',
      [
        h.q('max by (name) (unpoller_device_wan_receive_rate_bytes{source=~"$gateway"}) * 8', '{{name}} down'),
        h.q('max by (name) (unpoller_device_wan_transmit_rate_bytes{source=~"$gateway"}) * 8', '{{name}} up'),
      ],
      unit='bps',
    ),
    h.ts(
      'WAN latency',
      [
        h.q('max by (name) (unpoller_device_wan_latency_seconds{source=~"$gateway"})', '{{name}}'),
      ],
      unit='s',
    ),
    h.table(
      'Devices',
      [
        h.q('max by (name, source, type, model, version) (unpoller_device_info{source=~"$gateway"})'),
        h.q('max by (name, source) (unpoller_device_uptime_seconds{source=~"$gateway"})'),
        h.q('max by (name, source) (unpoller_device_cpu_utilization_ratio{source=~"$gateway"})'),
        h.q('max by (name, source) (unpoller_device_memory_utilization_ratio{source=~"$gateway"})'),
        h.q('max by (name, source) (unpoller_device_temperature_celsius{source=~"$gateway"})'),
        h.q('max by (name, source) (unpoller_device_upgradable{source=~"$gateway"})'),
      ],
      h=9,
      overrides=[
        // A device the controller lost reports an uptime of 0
        h.byName('Uptime', { unit: 's', mappings: h.valueMap([['0', 'offline', 'red']]), 'custom.cellOptions': { type: 'color-text' } }),
        h.byName('CPU', { unit: 'percentunit', decimals: 1 }),
        h.byName('Memory', { unit: 'percentunit', decimals: 1 }),
        h.byName('Temperature', { unit: 'celsius' }),
        h.byName('Update', { mappings: h.valueMap([['0', 'current', 'green'], ['1', 'available', 'orange']]), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus', 'Value #A'], rename={ name: 'Name', source: 'Controller', type: 'Type', model: 'Model', version: 'Firmware', 'Value #B': 'Uptime', 'Value #C': 'CPU', 'Value #D': 'Memory', 'Value #E': 'Temperature', 'Value #F': 'Update' }, order=['name', 'type', 'model', 'version', 'source']),
      ],
    ),
    h.ts(
      'Wi-Fi clients per access point',
      [
        h.q('sum by (name, band) (unpoller_device_radio_stations{source=~"$gateway"})', '{{name}} {{band}} GHz'),
      ],
      unit='none',
      decimals=0,
      w=8,
    ),
    h.ts(
      'Channel use',
      [
        h.q('max by (name, band) (unpoller_device_radio_channel_utilization_total_ratio{source=~"$gateway"})', '{{name}} {{band}} GHz'),
      ],
      unit='percentunit',
      w=8,
    ),
    h.ts(
      'Switch port errors',
      [
        h.q('topk(8, sum by (name, port_name) (rate(unpoller_device_port_receive_errors_total{source=~"$gateway"}[$__rate_interval]) + rate(unpoller_device_port_transmit_errors_total{source=~"$gateway"}[$__rate_interval]))) > 0', '{{name}} {{port_name}}'),
      ],
      unit='pps',
      noValue='No errors',
      w=8,
      desc='Ports with receive or transmit errors, at most 8',
    ),
    h.ts(
      'PoE power per switch',
      [h.q('sum by (name) (unpoller_device_port_poe_watts{source=~"$gateway"})', '{{name}}')],
      unit='watt',
    ),
    h.ts(
      'Traffic received per switch',
      [
        h.q('sum by (name) (rate(unpoller_device_port_receive_bytes_total{source=~"$gateway"}[$__rate_interval])) * 8', '{{name}}'),
      ],
      unit='bps',
    ),
    h.row('Site link'),
    h.stat(
      'Last handshake',
      [
        h.q('max by (router) (time() - wireguard_latest_handshake_seconds{job="fplnet-wireguard", interface="site-link"})', '{{router}}'),
      ],
      unit='s',
      decimals=0,
      text='value_and_name',
      w=6,
      h=8,
      desc='WireGuard renews it every 2 minutes while traffic flows; an idle link keeps the last one',
      steps=['green', 300, 'text'],
    ),
    h.ts(
      'Traffic, by gateway',
      [
        h.q('sum by (router) (rate(wireguard_sent_bytes_total{job="fplnet-wireguard", interface="site-link"}[$__rate_interval])) * 8', '{{router}} sent'),
        h.q('sum by (router) (rate(wireguard_received_bytes_total{job="fplnet-wireguard", interface="site-link"}[$__rate_interval])) * 8', '{{router}} received'),
      ],
      unit='bps',
      w=18,
      desc="Management traffic only: the NAS's pull from Apollo, Grafana and Gatus reading the other site",
    ),
  ],
)
