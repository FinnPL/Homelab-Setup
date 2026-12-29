local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'Ingress',
  uid='homelab-ingress',
  tags=['vieta', 'ingress', 'envoy', 'haproxy'],
  time='now-6h',
  vars=[
    h.promVar('Vieta'),
    h.queryVar('backend', 'label_values(envoy_cluster_upstream_rq_total{backend!=""}, backend)', label='Backend', allValue='.+'),
  ],
  panels=[
    h.row('Vieta gateway (Envoy)'),
    h.stat(
      'Requests',
      [h.q('sum(rate(envoy_cluster_upstream_rq_total{backend=~"$backend"}[5m]))')],
      unit='reqps',
      decimals=1,
      color='none',
    ),
    h.stat(
      '5xx (1h)',
      [
        h.q('sum(rate(envoy_cluster_upstream_rq_xx{backend=~"$backend", envoy_response_code_class="5"}[1h])) / sum(rate(envoy_cluster_upstream_rq_total{backend=~"$backend"}[1h]))'),
      ],
      unit='percentunit',
      decimals=2,
      steps=['green', 0.01, 'orange', 0.05, 'red'],
    ),
    h.stat(
      '4xx (1h)',
      [
        h.q('sum(rate(envoy_cluster_upstream_rq_xx{backend=~"$backend", envoy_response_code_class="4"}[1h])) / sum(rate(envoy_cluster_upstream_rq_total{backend=~"$backend"}[1h]))'),
      ],
      unit='percentunit',
      decimals=1,
      color='none',
    ),
    h.stat(
      'Latency p95 (1h)',
      [
        h.q('histogram_quantile(0.95, sum by (le) (rate(envoy_cluster_upstream_rq_time_bucket{backend=~"$backend"}[1h])))'),
      ],
      unit='ms',
      color='none',
    ),
    h.stat(
      'Client connections',
      [
        h.q('sum(envoy_http_downstream_cx_active{envoy_http_conn_manager_prefix=~"listener-.*"})'),
      ],
      color='none',
    ),
    h.stat(
      'Backends down',
      [
        h.q('count(sum by (backend) (envoy_cluster_membership_healthy{backend=~"$backend"}) == 0) or vector(0)'),
      ],
      steps=['green', 1, 'red'],
    ),
    h.ts(
      'Requests per backend',
      [
        h.q('sum by (backend) (rate(envoy_cluster_upstream_rq_total{backend=~"$backend"}[$__rate_interval]))', '{{backend}}'),
      ],
      unit='reqps',
    ),
    h.ts(
      '5xx per backend',
      [
        h.q('sum by (backend) (rate(envoy_cluster_upstream_rq_xx{backend=~"$backend", envoy_response_code_class="5"}[$__rate_interval]))', '{{backend}}'),
      ],
      unit='reqps',
    ),
    h.ts(
      'Latency p95 per backend',
      [
        h.q('histogram_quantile(0.95, sum by (le, backend) (rate(envoy_cluster_upstream_rq_time_bucket{backend=~"$backend"}[$__rate_interval])))', '{{backend}}'),
      ],
      unit='ms',
    ),
    h.table(
      'Backends',
      [
        h.q('sum by (backend_namespace, backend) (envoy_cluster_membership_healthy{backend=~"$backend"})'),
        h.q('sum by (backend_namespace, backend) (envoy_cluster_membership_total{backend=~"$backend"})'),
        h.q('sum by (backend_namespace, backend) (round(increase(envoy_cluster_upstream_cx_connect_fail{backend=~"$backend"}[1h])))'),
        h.q('sum by (backend_namespace, backend) (round(increase(envoy_cluster_upstream_rq_timeout{backend=~"$backend"}[1h])))'),
      ],
      w=12,
      transform=[
        h.merge(),
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ backend_namespace: 'Namespace', backend: 'Backend', 'Value #A': 'Healthy', 'Value #B': 'Endpoints', 'Value #C': 'Failed (1h)', 'Value #D': 'Timeouts (1h)' }, order=['backend_namespace', 'backend']),
      ],
    ),
    h.row('Edges (HAProxy)'),
    h.ts(
      'Connections per edge and name',
      [
        h.q('label_replace(sum by (router, proxy) (rate(haproxy_backend_sessions_total{job="fplnet-haproxy"}[$__rate_interval])), "proxy", "$1", "proxy", "site_(.+)\\\\.relay\\\\..+")', '{{router}} {{proxy}}'),
      ],
      unit='cps',
      placement='right',
      desc="nginx is the edge's own sites; site_* go to Vieta over the backbone",
      h=9,
    ),
    h.ts(
      'Rejected by the per-source limit',
      [
        h.q('sum by (router) (rate(haproxy_frontend_denied_connections_total{job="fplnet-haproxy", proxy="tls_in"}[$__rate_interval]))', '{{router}}'),
      ],
      unit='cps',
      h=9,
    ),
    h.table(
      'Backends',
      [h.q('max by (router, proxy) (haproxy_backend_active_servers{job="fplnet-haproxy"})')],
      w=12,
      overrides=[
        h.byName('Servers up', { thresholds: h.thresholds(['red', 1, 'green']), 'custom.cellOptions': { type: 'color-text' } }),
      ],
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ router: 'Edge', proxy: 'Backend', Value: 'Servers up' }),
      ],
    ),
    h.ts(
      'Traffic per edge',
      [
        h.q('sum by (router) (rate(haproxy_frontend_bytes_out_total{job="fplnet-haproxy", proxy="tls_in"}[$__rate_interval])) * 8', '{{router}} out'),
        h.q('sum by (router) (rate(haproxy_frontend_bytes_in_total{job="fplnet-haproxy", proxy="tls_in"}[$__rate_interval])) * 8', '{{router}} in'),
      ],
      unit='bps',
    ),
    h.row('Edges (nginx)'),
    h.ts(
      'Requests per edge',
      [
        h.q('sum by (router) (rate(nginx_http_requests_total{job="fplnet-nginx"}[$__rate_interval]))', '{{router}}'),
      ],
      unit='reqps',
    ),
    h.ts(
      'Open connections per edge',
      [h.q('sum by (router) (nginx_connections_active{job="fplnet-nginx"})', '{{router}}')],
      unit='none',
      decimals=0,
    ),
  ],
)
