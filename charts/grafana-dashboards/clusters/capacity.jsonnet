local h = import '../lib/homelab.libsonnet';

local prom = 'job="kube-prometheus-stack-prometheus"';
local etcdQuantile(metric) = 'histogram_quantile(0.99, sum by (le) (rate(%s_bucket{job="kube-etcd"}[$__rate_interval])))' % metric;

h.dashboard(
  'Capacity and restarts',
  uid='homelab-capacity',
  tags=['clusters'],
  time='now-7d',
  refresh='5m',
  vars=[
    h.siteVar(),
    h.promVar(),
  ],
  panels=[
    h.row('Memory and restarts'),
    h.table(
      'Containers closest to their memory limit',
      [
        h.q('topk(15, max by (namespace, pod, container) (container_memory_working_set_bytes{container!="", container!="POD"}) / max by (namespace, pod, container) (kube_pod_container_resource_limits{resource="memory"}))'),
      ],
      sort=['Of limit', true],
      w=12,
      h=9,
      overrides=[
        h.byName('Of limit', { unit: 'percentunit' }),
        h.byName('Of limit', { thresholds: h.thresholds(['green', 0.8, 'orange', 0.9, 'red']), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ Value: 'Of limit' }, order=['namespace', 'pod', 'container']),
      ],
    ),
    h.table(
      'Restarts (7 days)',
      [
        h.q('sort_desc(sum by (namespace, container) (round(increase(kube_pod_container_status_restarts_total[7d]))) > 0)'),
      ],
      sort=['Restarts', true],
      noValue='none',
      w=6,
      h=9,
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ Value: 'Restarts' }, order=['namespace', 'container']),
      ],
    ),
    h.table(
      'OOM kills (7 days)',
      [
        h.q('sort_desc(sum by (namespace, container) (round(increase(kube_pod_container_status_restarts_total[7d])) and on (namespace, pod, container) kube_pod_container_status_last_terminated_reason{reason="OOMKilled"} == 1) > 0)'),
      ],
      sort=['Restarts', true],
      noValue='none',
      w=6,
      h=9,
      desc='Restarts of containers whose last termination was an OOM kill',
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ Value: 'Restarts' }, order=['namespace', 'container']),
      ],
    ),
    h.ts(
      'Containers restarting, per 10 minutes',
      [
        h.q('count(increase(kube_pod_container_status_restarts_total[10m]) > 0) or vector(0)', 'containers'),
      ],
      unit='none',
      decimals=0,
      bars=true,
      w=24,
      h=6,
    ),
    h.row('Nodes'),
    h.bargauge(
      'Memory requested, of allocatable',
      [
        h.q('sum by (node) (kube_pod_container_resource_requests{resource="memory"}) / sum by (node) (kube_node_status_allocatable{resource="memory"})', '{{node}}'),
      ],
      unit='percentunit',
      min=0,
      max=1,
      h=7,
      names='top',
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.bargauge(
      'CPU requested, of allocatable',
      [
        h.q('sum by (node) (kube_pod_container_resource_requests{resource="cpu"}) / sum by (node) (kube_node_status_allocatable{resource="cpu"})', '{{node}}'),
      ],
      unit='percentunit',
      min=0,
      max=1,
      h=7,
      names='top',
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.bargauge(
      '/var free',
      [
        h.q('max by (nodename) ((node_filesystem_avail_bytes{job="node-exporter", mountpoint="/var"} / node_filesystem_size_bytes{job="node-exporter", mountpoint="/var"}) * on (instance) group_left (nodename) node_uname_info{job="node-exporter"})', '{{nodename}}'),
      ],
      unit='percentunit',
      min=0,
      max=1,
      h=7,
      names='top',
      desc='The kubelet evicts pods below 15 % free',
      steps=['red', 0.15, 'orange', 0.25, 'green'],
    ),
    h.ts(
      'CPU used, per node',
      [
        h.q('max by (nodename) ((1 - avg by (instance) (rate(node_cpu_seconds_total{job="node-exporter", mode="idle"}[$__rate_interval]))) * on (instance) group_left (nodename) node_uname_info{job="node-exporter"})', '{{nodename}}'),
      ],
      unit='percentunit',
      max=1,
      w=8,
    ),
    h.ts(
      'Memory used, per node',
      [
        h.q('max by (nodename) ((1 - node_memory_MemAvailable_bytes{job="node-exporter"} / node_memory_MemTotal_bytes{job="node-exporter"}) * on (instance) group_left (nodename) node_uname_info{job="node-exporter"})', '{{nodename}}'),
      ],
      unit='percentunit',
      max=1,
      w=8,
    ),
    h.ts(
      '/var used, per node',
      [
        h.q('max by (nodename) ((1 - node_filesystem_avail_bytes{job="node-exporter", mountpoint="/var"} / node_filesystem_size_bytes{job="node-exporter", mountpoint="/var"}) * on (instance) group_left (nodename) node_uname_info{job="node-exporter"})', '{{nodename}}'),
      ],
      unit='percentunit',
      max=1,
      thresholdStyle='line+area',
      steps=['transparent', 0.85, 'red'],
      w=8,
    ),
    h.row('Prometheus and Alertmanager'),
    h.stack([
      h.stat(
        'Targets down',
        [h.q('count(up == 0) or vector(0)')],
        decimals=0,
        desc='Scrape targets whose last scrape failed; the TargetDown alert names them',
        steps=['text', 1, 'red'],
      ),
      h.stat(
        'Rule failures (1h)',
        [h.q('round(sum(increase(prometheus_rule_evaluation_failures_total{%s}[1h])))' % prom)],
        decimals=0,
        desc='Failed evaluations of recording and alerting rules',
        steps=['text', 1, 'orange'],
      ),
    ]),
    h.stack([
      h.stat(
        'Unsent alerts (24h)',
        [h.q('round(sum(increase(alertmanager_notifications_failed_total[24h])))')],
        decimals=0,
        desc='Notifications Alertmanager failed to deliver. Its own alert about this may not get through either.',
        steps=['text', 1, 'red'],
      ),
      h.stat(
        'Oldest sample',
        [h.q('time() - min(prometheus_tsdb_lowest_timestamp_seconds{%s})' % prom)],
        unit='s',
        desc='Age of the oldest data kept, at most the retention time',
        color='none',
      ),
    ]),
    h.stack([
      h.stat(
        'Head series',
        [h.q('max(prometheus_tsdb_head_series{%s})' % prom, instant=false)],
        unit='short',
        graph=true,
        color='none',
      ),
      h.stat(
        'TSDB on disk',
        [h.q('max(prometheus_tsdb_storage_blocks_bytes{%s}) + max(prometheus_tsdb_wal_storage_size_bytes{%s})' % [prom, prom], instant=false)],
        unit='bytes',
        graph=true,
        desc='Blocks and write-ahead log',
        color='none',
      ),
    ]),
    h.ts(
      'Prometheus memory',
      [
        h.q('max(container_memory_working_set_bytes{namespace="monitoring", container="prometheus"})', 'working set'),
        h.q('max(kube_pod_container_resource_limits{namespace="monitoring", container="prometheus", resource="memory"})', 'limit'),
      ],
      unit='bytes',
      min=0,
      w=6,
    ),
    h.table(
      'Series per scrape job',
      [h.q('sort_desc(sum by (job) (scrape_samples_post_metric_relabeling))')],
      sort=['Samples per scrape', true],
      w=6,
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ job: 'Job', Value: 'Samples per scrape' }),
      ],
    ),
    h.row('etcd'),
    h.stack([
      h.stat(
        'Database of quota',
        [h.q('max(etcd_mvcc_db_total_size_in_bytes{job="kube-etcd"}) / max(etcd_server_quota_backend_bytes{job="kube-etcd"})')],
        unit='percentunit',
        decimals=1,
        desc='etcd rejects writes once its database reaches the quota',
        w=6,
        steps=['text', 0.7, 'orange', 0.85, 'red'],
      ),
      h.stat(
        'Leader changes (7d)',
        [h.q('round(max(increase(etcd_server_leader_changes_seen_total{job="kube-etcd"}[7d])))')],
        decimals=0,
        desc='With a single member, each one is an etcd restart',
        w=6,
        steps=['text', 1, 'orange'],
      ),
    ]),
    h.ts(
      'Disk latency p99',
      [
        h.q(etcdQuantile('etcd_disk_wal_fsync_duration_seconds'), 'WAL fsync'),
        h.q(etcdQuantile('etcd_disk_backend_commit_duration_seconds'), 'backend commit'),
      ],
      unit='s',
      min=0,
      w=9,
      desc='etcd suggests a p99 below 10 ms for WAL fsync and below 25 ms for backend commit',
    ),
    h.ts(
      'Database size',
      [
        h.q('max(etcd_mvcc_db_total_size_in_bytes{job="kube-etcd"})', 'allocated'),
        h.q('max(etcd_mvcc_db_total_size_in_use_in_bytes{job="kube-etcd"})', 'in use'),
      ],
      unit='bytes',
      min=0,
      w=9,
      desc='The gap between allocated and in use is free space inside the file; only a defragmentation returns it',
    ),
  ],
)
