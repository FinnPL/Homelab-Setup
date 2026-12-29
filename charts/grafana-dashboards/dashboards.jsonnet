local folders = {
  homelab: {
    title: 'Homelab',
    dashboards: {
      overview: import 'homelab/overview.jsonnet',
      dns: import 'homelab/dns.jsonnet',
      lan: import 'homelab/lan.jsonnet',
    },
  },
  clusters: {
    title: 'Clusters',
    dashboards: {
      capacity: import 'clusters/capacity.jsonnet',
      cilium: import 'clusters/cilium.jsonnet',
      security: import 'clusters/security.jsonnet',
    },
  },
  vieta: {
    title: 'Vieta',
    dashboards: {
      hardware: import 'vieta/hardware.jsonnet',
      icloud: import 'vieta/icloud.jsonnet',
      ingress: import 'vieta/ingress.jsonnet',
      ntp1: import 'vieta/ntp1.jsonnet',
      postgres: import 'vieta/postgres.jsonnet',
    },
  },
  minerva: {
    title: 'Minerva',
    dashboards: {
      nas: import 'minerva/nas.jsonnet',
    },
  },
  fplnet: {
    title: 'FPLNET',
    dashboards: {
      bgptools: import 'fplnet/bgptools.jsonnet',
      routers: import 'fplnet/routers.jsonnet',
      routing: import 'fplnet/routing.jsonnet',
    },
  },
  hausnetz: {
    title: 'Hausnetz',
    dashboards: {
      diagnostics: import 'hausnetz/diagnostics.jsonnet',
      overview: import 'hausnetz/overview.jsonnet',
      switches: import 'hausnetz/switches.jsonnet',
    },
  },
};

[
  {
    apiVersion: 'v1',
    kind: 'ConfigMap',
    metadata: {
      name: 'grafana-dashboard-%s-%s' % [dir, name],
      labels: { grafana_dashboard: '1', 'app.kubernetes.io/part-of': 'monitoring-stack' },
      annotations: { grafana_folder: folders[dir].title },
    },
    data: { ['%s-%s.json' % [dir, name]]: std.manifestJsonEx(folders[dir].dashboards[name], '  ') },
  }
  for dir in std.objectFields(folders)
  for name in std.objectFields(folders[dir].dashboards)
]
