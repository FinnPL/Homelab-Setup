local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'DNS',
  uid='homelab-dns',
  tags=['homelab', 'dns'],
  vars=[
    h.siteVar(),
    h.promVar(),
  ],
  panels=[
    h.row('Both sites'),
    h.ts(
      'Queries per second, by site',
      h.perSite('sum(rate(blocky_query_total{namespace="dns"}[$__rate_interval]))'),
      unit='reqps',
      stack='normal',
      desc='Stacked: the top line is both sites together',
    ),
    h.pie(
      'Share of queries',
      h.perSite('sum(increase(blocky_query_total{namespace="dns"}[$__range]))'),
      unit='short',
      decimals=0,
      desc="Queries each site's Blocky answered in the selected time range, LAN and the dns.relay.lippok.dev relay together",
    ),
    h.stack([
      h.stat(
        'Queries now',
        h.perSite('sum(rate(blocky_query_total{namespace="dns"}[5m]))') + [h.math('$A + $B', 'C')],
        unit='reqps',
        decimals=1,
        color='none',
        text='value_and_name',
        w=6,
        overrides=[
          h.byRef('C', { displayName: 'Both' }),
        ],
      ),
      h.stat(
        'Blocking',
        h.perSite('min(blocky_blocking_enabled{namespace="dns"})'),
        text='value_and_name',
        w=6,
        mappings=h.upDown('on', 'off'),
      ),
    ]),
    h.stat(
      'Blocked (1h)',
      h.perSite('sum(rate(blocky_response_total{namespace="dns", response_type="BLOCKED"}[1h])) / sum(rate(blocky_response_total{namespace="dns"}[1h]))'),
      unit='percentunit',
      decimals=0,
      color='none',
      text='value_and_name',
      w=6,
    ),
    h.stat(
      'From cache (1h)',
      h.perSite('sum(rate(blocky_response_total{namespace="dns", response_type="CACHED"}[1h])) / sum(rate(blocky_response_total{namespace="dns"}[1h]))'),
      unit='percentunit',
      decimals=0,
      color='none',
      text='value_and_name',
      w=6,
    ),
    h.stat(
      'Upstream p95 (1h)',
      h.perSite('histogram_quantile(0.95, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[1h])))'),
      unit='s',
      decimals=2,
      text='value_and_name',
      w=6,
      steps=['green', 0.5, 'orange', 1, 'red'],
    ),
    h.stat(
      'Unbound SERVFAIL (1h)',
      h.perSite('sum(rate(unbound_answer_rcodes_total{namespace="dns", rcode="SERVFAIL"}[1h])) / sum(rate(unbound_answer_rcodes_total{namespace="dns"}[1h]))'),
      unit='percentunit',
      decimals=1,
      text='value_and_name',
      w=6,
      steps=['green', 0.01, 'orange', 0.05, 'red'],
    ),
    h.ts(
      'Blocked per second, by site',
      h.perSite('sum(rate(blocky_response_total{namespace="dns", response_type="BLOCKED"}[$__rate_interval]))'),
      unit='reqps',
      stack='normal',
    ),
    h.ts(
      'Upstream latency p95, by site',
      h.perSite('histogram_quantile(0.95, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[$__rate_interval])))'),
      unit='s',
    ),
    h.row('Blocky at $site'),
    h.stat(
      'Queries',
      [h.q('sum(rate(blocky_query_total{namespace="dns"}[5m]))')],
      unit='reqps',
      decimals=1,
      color='none',
    ),
    h.stat(
      'Blocked (1h)',
      [
        h.q('sum(rate(blocky_response_total{namespace="dns", response_type="BLOCKED"}[1h])) / sum(rate(blocky_response_total{namespace="dns"}[1h]))'),
      ],
      unit='percentunit',
      decimals=1,
      color='none',
    ),
    h.stat(
      'From cache (1h)',
      [
        h.q('sum(rate(blocky_response_total{namespace="dns", response_type="CACHED"}[1h])) / sum(rate(blocky_response_total{namespace="dns"}[1h]))'),
      ],
      unit='percentunit',
      decimals=0,
      color='none',
    ),
    h.stat(
      'Upstream p95',
      [
        h.q('histogram_quantile(0.95, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[1h])))'),
      ],
      unit='s',
      color='none',
    ),
    h.stat(
      'Lists refreshed',
      [h.q('time() - max(blocky_last_list_group_refresh_timestamp_seconds{namespace="dns"})')],
      unit='s',
      decimals=0,
      steps=['green', 180000, 'red'],
    ),
    h.stat(
      'Blocking',
      [h.q('min(blocky_blocking_enabled{namespace="dns"})')],
      mappings=h.upDown('on', 'off'),
    ),
    h.ts(
      'Answers by type',
      [
        h.q('sum by (response_type) (rate(blocky_response_total{namespace="dns"}[$__rate_interval]))', '{{response_type}}'),
      ],
      unit='reqps',
      stack='normal',
    ),
    h.ts(
      'Blocked by list',
      [
        h.q('sum by (reason) (rate(blocky_response_total{namespace="dns", response_type="BLOCKED"}[$__rate_interval]))', '{{reason}}'),
      ],
      unit='reqps',
      stack='normal',
    ),
    h.ts(
      'Upstream latency (resolved)',
      [
        h.q('histogram_quantile(0.5, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[$__rate_interval])))', 'p50'),
        h.q('histogram_quantile(0.95, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[$__rate_interval])))', 'p95'),
        h.q('histogram_quantile(0.99, sum by (le) (rate(blocky_request_duration_seconds_bucket{namespace="dns", response_type="RESOLVED"}[$__rate_interval])))', 'p99'),
      ],
      unit='s',
    ),
    h.table(
      'Top clients (24h)',
      [h.q('topk(15, sum by (client) (increase(blocky_query_total{namespace="dns"}[24h])))')],
      sort=['Queries', true],
      w=12,
      overrides=[
        h.byName('Queries', { unit: 'short' }),
      ],
      transform=[
        h.organize(exclude=['Time', '__name__', 'endpoint', 'service', 'prometheus'], rename={ client: 'Client', Value: 'Queries' }),
      ],
    ),
    h.row('Unbound at $site'),
    h.stat(
      'Cache hits (1h)',
      [
        h.q('sum(rate(unbound_cache_hits_total{namespace="dns"}[1h])) / (sum(rate(unbound_cache_hits_total{namespace="dns"}[1h])) + sum(rate(unbound_cache_misses_total{namespace="dns"}[1h])))'),
      ],
      unit='percentunit',
      decimals=0,
      color='none',
    ),
    h.stat(
      'Recursion median',
      [h.q('max(unbound_recursion_time_seconds_median{namespace="dns"})')],
      unit='s',
      color='none',
    ),
    h.stat(
      'SERVFAIL (1h)',
      [
        h.q('sum(rate(unbound_answer_rcodes_total{namespace="dns", rcode="SERVFAIL"}[1h])) / sum(rate(unbound_answer_rcodes_total{namespace="dns"}[1h]))'),
      ],
      unit='percentunit',
      decimals=2,
      steps=['green', 0.01, 'orange', 0.05, 'red'],
    ),
    h.stat(
      'Bogus (24h)',
      [h.q('sum(increase(unbound_answers_bogus{namespace="dns"}[24h]))')],
      decimals=0,
      desc='Answers that failed DNSSEC validation',
      color='none',
    ),
    h.stat(
      'Dropped (24h)',
      [h.q('sum(increase(unbound_request_list_exceeded_total{namespace="dns"}[24h]))')],
      decimals=0,
      desc='Queries dropped because the request list was full',
      steps=['green', 1, 'orange'],
    ),
    h.stat(
      'Up',
      [h.q('min(unbound_up{namespace="dns"})')],
      mappings=h.upDown(),
    ),
    h.ts(
      'Answers other than NOERROR',
      [
        h.q('sum by (rcode) (rate(unbound_answer_rcodes_total{namespace="dns", rcode!="NOERROR"}[$__rate_interval]))', '{{rcode}}'),
      ],
      unit='reqps',
    ),
    h.ts(
      'DNSSEC',
      [
        h.q('sum(rate(unbound_answers_secure_total{namespace="dns"}[$__rate_interval]))', 'secure'),
        h.q('sum(rate(unbound_answers_bogus{namespace="dns"}[$__rate_interval]))', 'bogus'),
      ],
      unit='reqps',
    ),
    h.row('In-cluster DNS at $site'),
    h.ts(
      'Queries answered, per node',
      [
        h.q('sum by (node) (rate(hubble_dns_responses_total[$__rate_interval])) / sum by (node) (rate(hubble_dns_queries_total[$__rate_interval]))', '{{node}}'),
      ],
      unit='percentunit',
      min=0,
      max=1,
      desc="Responses seen per query by each node's Cilium agent. A node far below the others drops DNS in its datapath. Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.",
    ),
    h.ts(
      'Failed answers, per node',
      [
        h.q('sum by (node) (rate(hubble_dns_responses_total{rcode!="No Error", rcode!="Non-Existent Domain"}[$__rate_interval]))', '{{node}}'),
      ],
      unit='reqps',
      desc='Hubble flow metrics: no data at Minerva, which runs Cilium without Hubble.',
    ),
    h.ts(
      'CoreDNS answers by code',
      [h.q('sum by (rcode) (rate(coredns_dns_responses_total[$__rate_interval]))', '{{rcode}}')],
      unit='reqps',
      stack='normal',
    ),
    h.ts(
      'CoreDNS latency',
      [
        h.q('histogram_quantile(0.5, sum by (le) (rate(coredns_dns_request_duration_seconds_bucket[$__rate_interval])))', 'p50'),
        h.q('histogram_quantile(0.99, sum by (le) (rate(coredns_dns_request_duration_seconds_bucket[$__rate_interval])))', 'p99'),
      ],
      unit='s',
    ),
  ],
)
