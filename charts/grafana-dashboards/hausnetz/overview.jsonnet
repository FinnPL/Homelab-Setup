local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'Hausnetz overview',
  uid='hausnetz-overview',
  tags=['hausnetz'],
  time='now-30m',
  refresh=null,
  vars=[
    h.promVar('Vieta'),
  ],
  panels=[
    h.row('Server'),
    h.gauge(
      'CPU',
      [
        h.q('100 - (avg by (instance, server_name) (rate(node_cpu_seconds_total{job="node_exporter", mode="idle"}[5m])) * 100)', '{{server_name}}', instant=false),
      ],
      unit='percent',
      w=8,
      steps=['green', 80, 'red'],
    ),
    h.gauge(
      'Memory',
      [
        h.q('100 * (1 - (node_memory_MemAvailable_bytes{job="node_exporter"} / node_memory_MemTotal_bytes{job="node_exporter"}))', '{{server_name}}', instant=false),
      ],
      unit='percent',
      min=0,
      max=100,
      w=8,
      steps=['green', 80, 'red'],
    ),
    h.gauge(
      'Root disk used',
      [
        h.q('100 - (node_filesystem_avail_bytes{job="node_exporter", mountpoint="/"} / node_filesystem_size_bytes{job="node_exporter", mountpoint="/"} * 100)', '{{server_name}}', instant=false),
      ],
      unit='percent',
      w=8,
      steps=['green', 80, 'red'],
    ),
    h.row('Switches'),
    h.bargauge(
      'CPU (5m)',
      [h.q('tpSysMonitorCpu5Minutes{job="network_switches"}', '{{switch_name}}', instant=false)],
      unit='percent',
      min=0,
      max=100,
      display='gradient',
      w=12,
      h=10,
      steps=['green', 80, 'red'],
    ),
    h.bargauge(
      'Memory',
      [
        h.q('tpSysMonitorMemoryUtilization{job="network_switches"}', '{{switch_name}}', instant=false),
      ],
      unit='percent',
      min=0,
      max=100,
      display='gradient',
      w=12,
      h=10,
      steps=['green', 80, 'red'],
    ),
    h.row('Network'),
    h.ts(
      'T16 uplink',
      [
        h.q('sum(rate(ifHCInOctets{instance="192.168.42.160", ifAlias=~"RWTH.*"}[5m])) * 8', 'Download (Inbound)'),
        h.q('sum(rate(ifHCOutOctets{instance="192.168.42.160", ifAlias=~"RWTH.*"}[5m])) * 8 * -1', 'Upload (Outbound)'),
      ],
      unit='bps',
      w=8,
      h=7,
    ),
    h.ts(
      'R6 uplink',
      [
        h.q('sum(rate(ifHCInOctets{instance="192.168.42.230", ifAlias=~"RWTH.*"}[5m])) * 8', 'Download (Inbound)'),
        h.q('sum(rate(ifHCOutOctets{instance="192.168.42.230", ifAlias=~"RWTH.*"}[5m])) * 8 * -1', 'Upload (Outbound)'),
      ],
      unit='bps',
      w=8,
      h=7,
    ),
    h.ts(
      'Bridge',
      [
        h.q('sum(rate(ifHCInOctets{instance="192.168.42.160", ifAlias=~"Bridge.*"}[5m])) * 8', 'T16 inbound'),
        h.q('sum(rate(ifHCOutOctets{instance="192.168.42.160", ifAlias=~"Bridge.*"}[5m])) * 8 * -1', 'T16 outbound'),
        h.q('sum(rate(ifHCInOctets{instance="192.168.42.230", ifAlias=~"Bridge.*"}[5m])) * 8', 'R6 inbound'),
        h.q('sum(rate(ifHCOutOctets{instance="192.168.42.230", ifAlias=~"Bridge.*"}[5m])) * 8 * -1', 'R6 outbound'),
      ],
      unit='bps',
      w=8,
      h=7,
    ),
  ],
)
