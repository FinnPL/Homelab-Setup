local h = import '../lib/homelab.libsonnet';

// Keeps only the node tainted dedicated=database
local onDbNode = '* on (instance) group_left () (node_uname_info{job="node-exporter", nodename=~".*"} * on (nodename) group_left () label_replace(kube_node_spec_taint{key="dedicated", value="database"}, "nodename", "$1", "node", "(.*)"))';
local varFs(field) = 'node_filesystem_%s_bytes{job="node-exporter", mountpoint="/var"}' % field;
local prometheusBytes = 'sum(prometheus_tsdb_storage_blocks_bytes{job="kube-prometheus-stack-prometheus"} + prometheus_tsdb_wal_storage_size_bytes{job="kube-prometheus-stack-prometheus"})';
local postgresBytes = 'sum(cnpg_pg_database_size_bytes{namespace="cnpg-system"}) + sum(cnpg_collector_pg_wal{namespace="cnpg-system", value="size"})';

h.dashboard(
  'Hardware',
  uid='homelab-hardware',
  tags=['vieta', 'proxmox'],
  vars=[
    h.promVar('Vieta'),
  ],
  panels=[
    h.row('NUC (Proxmox)'),
    h.stat(
      'NUC CPU',
      [h.q('pve_cpu_usage_ratio{id="node/nuc"}')],
      unit='percentunit',
      decimals=0,
      color='none',
    ),
    h.stat(
      'NUC memory',
      [h.q('pve_memory_usage_bytes{id="node/nuc"} / pve_memory_size_bytes{id="node/nuc"}')],
      unit='percentunit',
      decimals=0,
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.stat(
      'NUC uptime',
      [h.q('pve_uptime_seconds{id="node/nuc"}')],
      unit='s',
      decimals=0,
      color='none',
    ),
    h.stat(
      'Guests running',
      [h.q('sum(pve_up{id=~"(qemu|lxc)/.*"} and on (id) pve_onboot_status == 1)')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Hottest sensor',
      [h.q('max(node_hwmon_temp_celsius{job="fplnet-node", router="gw1-aah1"})')],
      unit='celsius',
      desc="The NUC's sensors as gw1-aah1 (an LXC on it) reads them",
      steps=['green', 80, 'orange', 90, 'red'],
    ),
    h.stat(
      'Guests not backed up',
      [h.q('count(pve_not_backed_up_info) or vector(0)')],
      steps=['green', 1, 'orange'],
    ),
    h.table(
      'Guests',
      [
        h.q('max by (id, name, type) (pve_guest_info{template="0"})'),
        h.q('max by (id) (pve_up and on (id) pve_guest_info{template="0"})'),
        h.q('max by (id) (pve_cpu_usage_ratio and on (id) pve_guest_info{template="0"})'),
        h.q('max by (id) (pve_memory_usage_bytes / pve_memory_size_bytes and on (id) pve_guest_info{template="0"})'),
        h.q('max by (id) (pve_uptime_seconds and on (id) pve_guest_info{template="0"})'),
      ],
      w=16,
      overrides=[
        h.byName('CPU', { unit: 'percentunit' }),
        h.byName('Memory', { unit: 'percentunit' }),
        h.byName('Uptime', { unit: 's' }),
        h.byName('State', { mappings: h.upDown(), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus', 'Value #A', 'id'], rename={ name: 'Name', type: 'Type', 'Value #B': 'State', 'Value #C': 'CPU', 'Value #D': 'Memory', 'Value #E': 'Uptime' }, order=['name', 'type', 'Value #B', 'Value #C', 'Value #D', 'Value #E']),
      ],
    ),
    h.bargauge(
      'Storage',
      [
        h.q('label_replace(pve_disk_usage_bytes{id=~"storage/.*"} / pve_disk_size_bytes{id=~"storage/.*"}, "storage", "$1", "id", "storage/[^/]+/(.*)")', '{{storage}}'),
      ],
      unit='percentunit',
      min=0,
      max=1,
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.ts(
      'CPU per guest',
      [
        h.q('pve_cpu_usage_ratio{id=~"(qemu|lxc)/.*"} * on (id) group_left (name) pve_guest_info{template="0"}', '{{name}}'),
      ],
      unit='percentunit',
      w=8,
    ),
    h.ts(
      'Memory per guest',
      [
        h.q('pve_memory_usage_bytes{id=~"(qemu|lxc)/.*"} * on (id) group_left (name) pve_guest_info{template="0"}', '{{name}}'),
      ],
      unit='bytes',
      w=8,
    ),
    h.ts(
      'NUC sensors',
      [
        h.q('max by (chip) (node_hwmon_temp_celsius{job="fplnet-node", router="gw1-aah1"} > 0)', '{{chip}}'),
      ],
      unit='celsius',
      w=8,
    ),
    h.row('Nodes'),
    h.ts(
      'Temperature',
      [
        h.q('max by (nodename) (node_thermal_zone_temp{job="node-exporter"} * on (instance) group_left (nodename) node_uname_info{job="node-exporter"})', '{{nodename}}'),
      ],
      unit='celsius',
      desc='Only the Raspberry Pis expose a thermal zone',
    ),
    h.ts(
      'Network received per node',
      [
        h.q('sum by (nodename) (rate(node_network_receive_bytes_total{job="node-exporter", device!~"lo|cilium.*|lxc.*"}[$__rate_interval]) * on (instance) group_left (nodename) node_uname_info{job="node-exporter"}) * 8', '{{nodename}}'),
      ],
      unit='bps',
    ),
    h.row('DB worker disk'),
    h.ts(
      '/var on the DB worker by consumer',
      [
        h.q(prometheusBytes, 'Prometheus'),
        h.q(postgresBytes, 'Postgres (databases + WAL)'),
        h.q('sum(%s - %s %s) - %s - (%s)' % [varFs('size'), varFs('avail'), onDbNode, prometheusBytes, postgresBytes], 'rest (images, Loki, other volumes)'),
      ],
      unit='bytes',
      min=0,
      stack='normal',
      w=16,
      desc='Prometheus and Postgres report their own size; the rest is /var used minus both',
    ),
    h.stack([
      h.stat('/var size', [h.q('sum(%s %s)' % [varFs('size'), onDbNode])], unit='bytes', color='none'),
      h.stat(
        'Postgres databases',
        [h.q('sum(cnpg_pg_database_size_bytes{namespace="cnpg-system"})')],
        unit='bytes',
        color='none',
      ),
    ]),
    h.stat(
      '/var free',
      [h.q('sum((%s / %s) %s)' % [varFs('avail'), varFs('size'), onDbNode])],
      unit='percentunit',
      decimals=0,
      h=8,
      steps=['red', 0.15, 'orange', 0.25, 'green'],
    ),
  ],
)
