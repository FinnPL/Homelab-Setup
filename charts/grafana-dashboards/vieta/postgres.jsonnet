// The CloudNativePG cluster cnpg-system/cnpg-cluster and its PgBouncer poolers
local h = import '../lib/homelab.libsonnet';

local db = 'job="cnpg-system/cnpg-cluster"';
// The series without datname are the shared catalogs
local dbs = db + ', datname!~"template[01]|"';
local pools = 'job="cnpg-system/cnpg-cluster-poolers", database!~"pgbouncer|postgres"';
local hitRatio(by) = 'sum %(by)s (rate(cnpg_pg_stat_database_blks_hit{%(s)s}[1h])) / (sum %(by)s (rate(cnpg_pg_stat_database_blks_hit{%(s)s}[1h])) + sum %(by)s (rate(cnpg_pg_stat_database_blks_read{%(s)s}[1h])))' % { by: by, s: dbs };

local columns = [
  ['Size', 'max by (datname) (cnpg_pg_database_size_bytes{%s})' % dbs, { unit: 'bytes', decimals: 1 }],
  ['Connections', 'sum by (datname) (cnpg_backends_total{%s})' % dbs, { decimals: 0, noValue: '0' }],
  ['Commits/s', 'sum by (datname) (rate(cnpg_pg_stat_database_xact_commit{%s}[5m]))' % dbs, { decimals: 2 }],
  ['Rollbacks/s', 'sum by (datname) (rate(cnpg_pg_stat_database_xact_rollback{%s}[5m]))' % dbs, { decimals: 2 }],
  ['Cache hit (1h)', hitRatio('by (datname)'), { unit: 'percentunit', decimals: 1, thresholds: h.thresholds(['red', 0.9, 'orange', 0.99, 'text']), 'custom.cellOptions': { type: 'color-text' } }],
  ['Deadlocks (24h)', 'round(sum by (datname) (increase(cnpg_pg_stat_database_deadlocks{%s}[24h])))' % dbs, { decimals: 0, thresholds: h.thresholds(['text', 1, 'orange']), 'custom.cellOptions': { type: 'color-text' } }],
  ['Temp files (24h)', 'sum by (datname) (increase(cnpg_pg_stat_database_temp_bytes{%s}[24h]))' % dbs, { unit: 'bytes', decimals: 1 }],
];
local ref(i) = std.char(std.codepoint('A') + i);

h.dashboard(
  'Postgres',
  uid='cloudnative-pg',
  tags=['vieta', 'postgres', 'cloudnativepg'],
  vars=[
    h.promVar('Vieta'),
  ],
  panels=[
    h.row('Status'),
    h.stat(
      'Instance',
      [h.q('cnpg_collector_up{%s}' % db)],
      color='background',
      mappings=h.upDown(),
      steps=['red'],
      desc='The cluster runs a single instance, so every database is down with it',
    ),
    h.stat('Version', [h.q('cnpg_collector_postgres_version{%s}' % db, '{{full}}')], text='name'),
    h.stat('Uptime', [h.q('time() - cnpg_pg_postmaster_start_time{%s}' % db)], unit='dtdurations'),
    h.stat(
      'Connections used',
      [h.q('sum(cnpg_backends_total{%s}) / max(cnpg_pg_settings_setting{%s, name="max_connections"})' % [db, db])],
      unit='percentunit',
      decimals=0,
      steps=['green', 0.8, 'orange', 0.9, 'red'],
      desc='Server connections of max_connections. Apps connect through the PgBouncer poolers.',
    ),
    h.stat(
      'Longest transaction',
      [h.q('max(cnpg_backends_max_tx_duration_seconds{%s})' % db)],
      unit='s',
      decimals=1,
      steps=['text', 300, 'orange', 3600, 'red'],
      desc='An open transaction holds back vacuum for every table',
    ),
    h.stat('Waiting on locks', [h.q('sum(cnpg_backends_waiting_total{%s})' % db)], steps=['green', 1, 'orange']),
    h.stat('Data', [h.q('sum(cnpg_pg_database_size_bytes{%s})' % db)], unit='bytes', decimals=1, desc='All databases'),
    h.stat('WAL on disk', [h.q('cnpg_collector_pg_wal{%s, value="size"}' % db)], unit='bytes', decimals=1),
    h.stat(
      'Cache hit (1h)',
      [h.q(hitRatio(''))],
      unit='percentunit',
      decimals=1,
      steps=['red', 0.9, 'orange', 0.99, 'green'],
      desc='Block reads served from shared buffers',
    ),
    h.stat('Deadlocks (24h)', [h.q('round(sum(increase(cnpg_pg_stat_database_deadlocks{%s}[24h])))' % db)], steps=['green', 1, 'orange']),
    h.stat('Pooler clients waiting', [h.q('sum(cnpg_pgbouncer_pools_cl_waiting{%s})' % pools)], steps=['green', 1, 'orange']),
    h.stat(
      'Exporter errors',
      [h.q('(sum(cnpg_collector_last_collection_error{%s}) or vector(0)) + (sum(cnpg_pgbouncer_last_collection_error{job="cnpg-system/cnpg-cluster-poolers"}) or vector(0))' % db)],
      steps=['green', 1, 'red'],
      desc='A failed metrics query on the instance or a pooler leaves the panels below stale',
    ),

    h.row('Databases'),
    h.table(
      'Databases',
      [h.q(c[1], refId=ref(i)) for i in std.range(0, std.length(columns) - 1) for c in [columns[i]]],
      sort=['Database', false],
      h=8,
      overrides=[h.byName(columns[i][0], columns[i][2]) for i in std.range(0, std.length(columns) - 1)],
      transform=[
        h.merge(),
        h.organize(
          exclude=['Time'],
          rename={ datname: 'Database' } + { ['Value #' + ref(i)]: columns[i][0] for i in std.range(0, std.length(columns) - 1) },
          order=['datname'] + ['Value #' + ref(i) for i in std.range(0, std.length(columns) - 1)],
        ),
      ],
    ),
    h.ts(
      'Commits per database',
      [h.q('sum by (datname) (rate(cnpg_pg_stat_database_xact_commit{%s}[$__rate_interval]))' % dbs, '{{datname}}')],
      unit='count:tx/s',
      min=0,
    ),
    h.ts(
      'Database size',
      [h.q('max by (datname) (cnpg_pg_database_size_bytes{%s})' % dbs, '{{datname}}')],
      unit='bytes',
      min=0,
    ),

    h.row('Connections'),
    h.ts(
      'Server connections by state',
      [h.q('sum by (state) (cnpg_backends_total{%s})' % db, '{{state}}')],
      stack='normal',
      min=0,
    ),
    h.ts(
      'Longest transaction per database',
      [h.q('max by (datname) (cnpg_backends_max_tx_duration_seconds{%s})' % dbs, '{{datname}}')],
      unit='s',
      min=0,
    ),

    h.row('WAL and checkpoints'),
    h.ts(
      'WAL written',
      [h.q('rate(cnpg_collector_wal_bytes{%s}[$__rate_interval])' % db, 'WAL')],
      unit='Bps',
      min=0,
    ),
    h.ts(
      'Checkpoints per hour',
      [
        h.q('increase(cnpg_pg_stat_checkpointer_checkpoints_timed{%s}[1h])' % db, 'timed'),
        h.q('increase(cnpg_pg_stat_checkpointer_checkpoints_req{%s}[1h])' % db, 'requested'),
      ],
      min=0,
      desc='Requested checkpoints mean WAL reached max_wal_size before checkpoint_timeout',
    ),

    h.row('PgBouncer'),
    h.ts(
      'Pooler clients',
      [
        h.q('sum by (database) (cnpg_pgbouncer_pools_cl_active{%s})' % pools, '{{database}} active'),
        h.q('sum by (database) (cnpg_pgbouncer_pools_cl_waiting{%s})' % pools, '{{database}} waiting'),
      ],
      min=0,
      w=8,
    ),
    h.ts(
      'Pooler server connections',
      [h.q('sum by (database) (cnpg_pgbouncer_pools_sv_active{%(p)s} + cnpg_pgbouncer_pools_sv_idle{%(p)s} + cnpg_pgbouncer_pools_sv_used{%(p)s})' % { p: pools }, '{{database}}')],
      min=0,
      w=8,
      desc='Connections the poolers hold open to Postgres, busy or idle',
    ),
    h.ts(
      'Longest client wait',
      [h.q('max by (database) (cnpg_pgbouncer_pools_maxwait{%s} + cnpg_pgbouncer_pools_maxwait_us{%s} / 1e6)' % [pools, pools], '{{database}}')],
      unit='s',
      min=0,
      softMax=1,
      w=8,
      desc='The longest a client in the queue has waited for a server connection',
    ),
  ],
)
