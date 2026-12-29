local h = import '../lib/homelab.libsonnet';

h.dashboard(
  'iCloud VM',
  uid='homelab-icloud',
  tags=['vieta', 'icloud'],
  vars=[
    h.promVar('Vieta'),
  ],
  panels=[
    h.stat(
      'VM',
      [h.q('up{job="icloud-vm"}')],
      w=3,
      mappings=h.valueMap([['0', 'down'], ['1', 'up']]),
      steps=['red', 1, 'green'],
    ),
    h.stat(
      'Processes',
      [h.q('icloud_processes{job="icloud-vm"}')],
      w=3,
      steps=['red', 1, 'green'],
    ),
    h.stat(
      'Photos folder',
      [h.q('icloud_photos_folder_present{job="icloud-vm"}')],
      w=3,
      mappings=h.valueMap([['0', 'missing'], ['1', 'present']]),
      steps=['red', 1, 'green'],
    ),
    h.stat(
      'Mode',
      [h.q('icloud_import_dry_run{job="icloud-vm"}')],
      w=3,
      mappings=h.valueMap([['0', 'import'], ['1', 'dry-run']]),
      steps=['green', 1, 'orange'],
    ),
    h.stat(
      'Last success',
      [h.q('time() - icloud_import_last_success_timestamp_seconds{job="icloud-vm"}')],
      unit='s',
      w=3,
      steps=['green', 1800, 'orange', 86400, 'red'],
    ),
    h.stat(
      'Script update',
      [h.q('time() - icloud_import_last_update_timestamp_seconds{job="icloud-vm"}')],
      unit='s',
      w=3,
      steps=['green', 3600, 'orange', 172800, 'red'],
    ),
    h.stat(
      'Newest file',
      [h.q('time() - icloud_photos_newest_file_timestamp_seconds{job="icloud-vm"}')],
      unit='s',
      w=3,
      steps=['green', 259200, 'orange', 604800, 'red'],
    ),
    h.stat(
      'iCloud files',
      [h.q('icloud_photos_files{job="icloud-vm"}')],
      w=3,
    ),
    h.stat(
      'Last import run',
      [h.q('icloud_import_files{job="icloud-vm"}', '{{result}}')],
      text='value_and_name',
      w=24,
    ),
    h.ts(
      'iCloud folder and download',
      [
        h.q('icloud_photos_files{job="icloud-vm"}', 'files in iCloud folder'),
        h.q('icloud_import_files{job="icloud-vm",result="pending"}', 'not downloaded yet'),
        h.q('icloud_import_files{job="icloud-vm",result="known"}', 'in archive'),
      ],
      unit='none',
      spanNulls=true,
    ),
    h.ts(
      'Copied per run',
      [
        h.q('icloud_import_files{job="icloud-vm",result="copied"}', 'copied'),
        h.q('icloud_import_files{job="icloud-vm",result="duplicate"}', 'duplicate'),
        h.q('icloud_import_files{job="icloud-vm",result="errors"}', 'errors'),
      ],
      unit='none',
      spanNulls=true,
    ),
    h.timeline(
      'Import run',
      [h.q('icloud_import_last_run_success{job="icloud-vm"}', 'run')],
      w=24,
      h=5,
      mappings=h.valueMap([['0', 'failed'], ['1', 'ok']]),
      steps=['red', 1, 'green'],
    ),
    h.ts(
      'Network received',
      [h.q('sum(rate(windows_net_bytes_received_total{job="icloud-vm"}[5m]))', 'received')],
      unit='Bps',
      spanNulls=true,
      w=8,
    ),
    h.ts(
      'C: free',
      [h.q('windows_logical_disk_free_bytes{job="icloud-vm",volume="C:"}', 'free')],
      unit='bytes',
      spanNulls=true,
      w=8,
    ),
    h.ts(
      'CPU and memory',
      [
        h.q('100 - avg(rate(windows_cpu_time_seconds_total{job="icloud-vm",mode="idle"}[5m])) * 100', 'CPU %'),
        h.q('100 * (1 - windows_memory_available_bytes{job="icloud-vm"} / windows_memory_physical_total_bytes{job="icloud-vm"})', 'memory %'),
      ],
      unit='percent',
      spanNulls=true,
      w=8,
    ),
  ],
)
