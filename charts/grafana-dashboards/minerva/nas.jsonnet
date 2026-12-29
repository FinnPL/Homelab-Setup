local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'NAS',
  uid='minerva-nas',
  tags=['minerva', 'nas', 'zfs'],
  vars=[
    h.promVar('Minerva'),
  ],
  panels=[
    h.row('Pool nas'),
    h.stat(
      'Pool state',
      [
        h.q('node_zfs_zpool_state{job="minerva-nas-node", zpool="nas"} == 1', '{{state}}'),
      ],
      color='background',
      text='name',
      desc='node_zfs_zpool_state for pool nas; any state other than online means lost redundancy or a stopped pool.',
      steps=['red'],
      overrides=[
        h.byName('online', { color: h.fixedColor('green') }),
      ],
    ),
    h.stat(
      'Used',
      [
        h.q('zfs_pool_allocated_bytes{job="minerva-nas-node"} / zfs_pool_size_bytes{job="minerva-nas-node"}'),
      ],
      unit='percentunit',
      decimals=1,
      color='background',
      desc='zfs_pool_allocated_bytes / zfs_pool_size_bytes.',
      steps=['green', 0.8, 'orange', 0.9, 'red'],
    ),
    h.stat(
      'Free',
      [
        h.q('zfs_pool_size_bytes{job="minerva-nas-node"} - zfs_pool_allocated_bytes{job="minerva-nas-node"}'),
      ],
      unit='bytes',
      color='none',
      desc='zfs_pool_size_bytes - zfs_pool_allocated_bytes.',
    ),
    h.stat(
      'Data errors',
      [h.q('zfs_pool_data_errors{job="minerva-nas-node"}')],
      color='background',
      desc='zfs_pool_data_errors: files the mirror could not repair (zpool status -v lists them).',
      steps=['green', 1, 'red'],
    ),
    h.stat(
      'Since last scrub',
      [
        h.q('time() - zfs_pool_scrub_end_timestamp_seconds{job="minerva-nas-node"}'),
      ],
      unit='dtdurations',
      color='background',
      desc='Time since zfs_pool_scrub_end_timestamp_seconds; the scrub timer runs on the 1st of each month.',
      steps=['green', 3024000, 'orange'],
    ),
    h.stat(
      'Last scrub errors',
      [h.q('zfs_pool_scrub_errors{job="minerva-nas-node"}')],
      color='background',
      desc='zfs_pool_scrub_errors: unrepairable errors found by the last scrub.',
      steps=['green', 1, 'red'],
    ),
    h.row('Drives'),
    h.table(
      'Drives',
      [
        h.q('max by (serial) (zfs_disk_online{job="minerva-nas-node"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (zfs_disk_errors{job="minerva-nas-node", type="read"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (zfs_disk_errors{job="minerva-nas-node", type="write"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (zfs_disk_errors{job="minerva-nas-node", type="checksum"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (smartctl_device_smart_status{job="minerva-nas-smartctl"} * on (device) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (smartctl_scsi_grown_defect_list{job="minerva-nas-smartctl"} * on (device) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (smartctl_device_temperature{job="minerva-nas-smartctl", temperature_type="current"} * on (device) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (smart_selftest_last_result{job="minerva-nas-node"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) ((smart_power_on_hours{job="minerva-nas-node"} - smart_selftest_last_power_on_hours{job="minerva-nas-node"}) * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
        h.q('max by (serial) (smart_power_on_hours{job="minerva-nas-node"} * on (disk) group_left (serial) nas_disk_info{job="minerva-nas-node"})'),
      ],
      h=5,
      desc="One row per pool drive, keyed by serial: ZFS vdev state and error counters (zfs_disk_*), SMART health, grown defect list and temperature (smartctl_exporter), last SCSI self-test result and its age on the drive's power-on clock (smart_selftest_*).",
      overrides=[
        h.byName('ZFS state', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['red', 1, 'green']), mappings: h.upDown('ONLINE', 'NOT ONLINE') }),
        h.byName('SMART', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['red', 1, 'green']), mappings: h.upDown('OK', 'FAILED') }),
        h.byName('Read err', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 1, 'red']) }),
        h.byName('Write err', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 1, 'red']) }),
        h.byName('Cksum err', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 1, 'red']) }),
        h.byName('Temp', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 50, 'orange', 55, 'red']), unit: 'celsius' }),
        h.byName('Last self-test', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 1, 'orange', 3, 'red', 15, 'blue']), mappings: h.valueMap([['0', 'passed', 'green'], ['1', 'aborted', 'orange'], ['2', 'aborted', 'orange'], ['3', 'failed', 'red'], ['4', 'failed', 'red'], ['5', 'failed', 'red'], ['6', 'failed', 'red'], ['7', 'failed', 'red'], ['15', 'running', 'blue']]) }),
        h.byName('Self-test age', { unit: 'h' }),
        h.byName('Power-on', { unit: 'h' }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time'], rename={ 'Value #A': 'ZFS state', 'Value #B': 'Read err', 'Value #C': 'Write err', 'Value #D': 'Cksum err', 'Value #E': 'SMART', 'Value #F': 'Grown defects', 'Value #G': 'Temp', 'Value #H': 'Last self-test', 'Value #I': 'Self-test age', 'Value #J': 'Power-on', serial: 'Serial' }, order=['serial', 'Value #A', 'Value #B', 'Value #C', 'Value #D', 'Value #E', 'Value #F', 'Value #G', 'Value #H', 'Value #I', 'Value #J']),
      ],
    ),
    h.ts(
      'Drive temperature',
      [
        h.q('max by (serial) (smartctl_device_temperature{job="minerva-nas-smartctl", temperature_type="current"} * on (device) group_left (serial) nas_disk_info{job="minerva-nas-node"})', '{{serial}}'),
      ],
      unit='celsius',
      desc='smartctl_device_temperature (current) per drive serial; the drives trip at 60 °C.',
      overrides=[
        h.byName('ZA1BL1RN0000C844NZ31', { color: h.fixedColor('blue') }),
        h.byName('ZA1BGDCY0000C843FHBP', { color: h.fixedColor('purple') }),
      ],
    ),
    h.ts(
      'Grown defect list',
      [
        h.q('max by (serial) (smartctl_scsi_grown_defect_list{job="minerva-nas-smartctl"} * on (device) group_left (serial) nas_disk_info{job="minerva-nas-node"})', '{{serial}}'),
      ],
      unit='none',
      desc='smartctl_scsi_grown_defect_list per drive serial: sectors the drive has remapped since manufacture.',
      overrides=[
        h.byName('ZA1BL1RN0000C844NZ31', { color: h.fixedColor('blue') }),
        h.byName('ZA1BGDCY0000C843FHBP', { color: h.fixedColor('purple') }),
      ],
    ),
    h.row('Backups and snapshots'),
    h.table(
      'Pull sources',
      [
        h.q('max by (source) (backup_pull_configured{job="minerva-nas-node"})'),
        h.q('max by (source) (time() - backup_pull_last_success_timestamp_seconds{job="minerva-nas-node"})'),
      ],
      w=12,
      h=6,
      desc='backup_pull_configured (1 when the source has paths) and the time since backup_pull_last_success_timestamp_seconds.',
      overrides=[
        h.byName('Configured', { mappings: h.valueMap([['1', 'yes', 'text'], ['0', 'no paths', 'text']]) }),
        h.byName('Since last success', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 93600, 'red']), unit: 'dtdurations' }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time'], rename={ source: 'Source', 'Value #A': 'Configured', 'Value #B': 'Since last success' }, order=['source', 'Value #A', 'Value #B']),
      ],
    ),
    h.table(
      'Newest snapshot',
      [
        h.q('max by (dataset) (time() - zfs_snapshot_newest_timestamp_seconds{job="minerva-nas-node"})'),
      ],
      w=12,
      h=6,
      desc='Time since zfs_snapshot_newest_timestamp_seconds per dataset; sanoid snapshots nas/backup hourly.',
      overrides=[
        h.byName('Age', { 'custom.cellOptions': { type: 'color-background', mode: 'basic' }, thresholds: h.thresholds(['green', 7200, 'red']), unit: 'dtdurations' }),
      ],
      transform=[
        h.merge(),
        h.organize(exclude=['Time'], rename={ dataset: 'Dataset', Value: 'Age' }),
      ],
    ),
    h.row('NAS VM and HBA'),
    h.stat(
      'Exporters up',
      [h.q('min(up{job=~"minerva-nas-(node|smartctl)"})')],
      color='background',
      desc='up for the minerva-nas-node and minerva-nas-smartctl scrape jobs.',
      mappings=h.upDown('UP', 'DOWN'),
      steps=['red', 1, 'green'],
    ),
    h.stat(
      'Failed units',
      [
        h.q('count(node_systemd_unit_state{job="minerva-nas-node", state="failed"} == 1) or vector(0)'),
      ],
      color='background',
      desc='Count of node_systemd_unit_state{state="failed"} == 1 on the NAS.',
      steps=['green', 1, 'red'],
    ),
    h.stat(
      'Metrics age',
      [
        h.q('time() - nas_metrics_last_success_timestamp_seconds{job="minerva-nas-node"}'),
      ],
      unit='dtdurations',
      color='background',
      desc='Time since nas_metrics_last_success_timestamp_seconds; the nas-metrics timer runs every 5 minutes.',
      steps=['green', 900, 'red'],
    ),
    h.stat(
      'HBA temperature',
      [h.q('hba_roc_temperature_celsius{job="minerva-nas-node"}', instant=false)],
      unit='celsius',
      color='background',
      graph=true,
      desc='hba_roc_temperature_celsius: SAS3008 controller chip (storcli).',
      steps=['green', 70, 'orange', 80, 'red'],
    ),
    h.stat(
      'ARC size',
      [h.q('node_zfs_arc_size{job="minerva-nas-node"}')],
      unit='bytes',
      color='none',
      desc="node_zfs_arc_size: ZFS read cache in the VM's RAM.",
    ),
    h.stat(
      'Memory available',
      [h.q('node_memory_MemAvailable_bytes{job="minerva-nas-node"}')],
      unit='bytes',
      color='none',
      desc='node_memory_MemAvailable_bytes.',
    ),
    h.ts(
      'Pool throughput',
      [
        h.q('sum(rate(node_zfs_zpool_dataset_nread{job="minerva-nas-node", zpool="nas"}[5m]))', 'read'),
        h.q('sum(rate(node_zfs_zpool_dataset_nwritten{job="minerva-nas-node", zpool="nas"}[5m]))', 'written'),
      ],
      unit='Bps',
      w=24,
      desc='Sum over datasets of rate(node_zfs_zpool_dataset_nread/nwritten) in pool nas.',
    ),
  ],
)
