local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'Security baseline',
  uid='homelab-security',
  tags=['clusters', 'security'],
  vars=[
    h.siteVar(),
    h.promVar(),
    h.lokiVar(),
  ],
  panels=[
    h.row('Process executions (Tetragon)'),
    h.stat(
      'Executions (24h)',
      [h.q('sum(increase(tetragon_events_total{event_type="PROCESS_EXEC"}[24h]))')],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Binaries seen (24h)',
      [
        h.q('count(count by (binary) (increase(tetragon_events_total{event_type="PROCESS_EXEC"}[24h]) > 0))'),
      ],
      decimals=0,
      color='none',
    ),
    h.stat(
      'Pod shells (24h)',
      [
        h.loki('sum(count_over_time({job="tetragon"} | json binary="process_exec.process.binary", namespace="process_exec.process.pod.namespace", pod="process_exec.process.pod.name", args="process_exec.process.arguments" | binary=~"(/usr)?/bin/(ba|da|a|z)?sh" | namespace!="" | args!="/lifecycle/ak healthcheck" | args!~".*/controller/manager wal-archive.*" [24h]))', instant=true),
      ],
      decimals=0,
      noValue='0',
      color='none',
      desc="Without authentik's healthcheck probe and Postgres' archive_command",
    ),
    h.stat(
      'Events dropped (24h)',
      [h.q('sum(increase(tetragon_ringbuf_perf_event_lost_total[24h])) or vector(0)')],
      decimals=0,
      steps=['green', 1, 'orange'],
    ),
    h.ts(
      'Executions per namespace',
      [
        h.q('label_replace(topk(8, sum by (exported_namespace) (rate(tetragon_events_total{event_type="PROCESS_EXEC"}[$__rate_interval]))), "exported_namespace", "host", "exported_namespace", "")', '{{exported_namespace}}'),
      ],
      unit='ops',
    ),
    h.table(
      'Binaries per workload (24h)',
      [
        h.q('label_replace(topk(25, sum by (exported_namespace, workload, binary) (round(increase(tetragon_events_total{event_type="PROCESS_EXEC"}[24h]))) > 0), "exported_namespace", "host", "exported_namespace", "")'),
      ],
      sort=['Executions', true],
      w=12,
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ exported_namespace: 'Namespace', workload: 'Workload', binary: 'Binary', Value: 'Executions' }, order=['exported_namespace', 'workload', 'binary']),
      ],
    ),
    h.logs(
      'Shells started in pods',
      [
        h.loki('{job="tetragon"} | json binary="process_exec.process.binary", namespace="process_exec.process.pod.namespace", pod="process_exec.process.pod.name", args="process_exec.process.arguments" | binary=~"(/usr)?/bin/(ba|da|a|z)?sh" | namespace!="" | args!="/lifecycle/ak healthcheck" | args!~".*/controller/manager wal-archive.*" | line_format "{{.namespace}}/{{.pod}}  {{.binary}} {{.args}}"'),
      ],
      h=9,
      desc="Without authentik's healthcheck probe and Postgres' archive_command",
    ),
    h.row('Network'),
    h.stat(
      'Policy drops from the internet (24h)',
      [
        h.q('sum(increase(hubble_drop_total{reason="POLICY_DENIED", source=~"reserved:world.*"}[24h])) or vector(0)'),
      ],
      decimals=0,
      color='none',
      w=6,
      desc='Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.',
    ),
    h.ts(
      'Policy drops from the internet, by destination',
      [
        h.q('60 * sum by (destination) (rate(hubble_drop_total{reason="POLICY_DENIED", source=~"reserved:world.*"}[$__rate_interval]))', '{{destination}}'),
      ],
      unit='count:p/min',
      w=18,
      desc='Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.',
    ),
    h.row('Admission (Kyverno)'),
    h.stat(
      'Requests denied (24h)',
      [
        h.q('sum(increase(kyverno_admission_requests_total{request_allowed="false"}[24h])) or vector(0)'),
      ],
      decimals=0,
      color='none',
      w=6,
    ),
    h.ts(
      'Policy failures',
      [
        h.q('sum by (policy_name) (rate(kyverno_validating_policy_results_total{result="fail"}[$__rate_interval]))', '{{policy_name}}'),
      ],
      unit='ops',
      w=18,
    ),
    h.row('Logins at Vieta'),
    h.logs(
      'Proxmox authentication failures',
      [h.loki('{job="proxmox-syslog"} |~ "(?i)authentication fail"', ds=h.ds.siteLoki('Vieta'))],
      w=12,
      h=8,
    ),
    h.ts(
      'Authentik responses by status',
      [
        h.q('sum by (status) (rate(django_http_responses_total_by_status_total{namespace="authentik"}[$__rate_interval]))', '{{status}}', ds=h.ds.site('Vieta')),
      ],
      unit='reqps',
      stack='normal',
    ),
  ],
)
