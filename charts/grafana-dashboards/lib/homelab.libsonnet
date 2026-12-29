local when(v, f) = if v == null then {} else f(v);
local letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

local sites = {
  Vieta: { prometheus: 'prometheus', loki: 'loki' },
  Minerva: { prometheus: 'prometheus-minerva', loki: 'loki-minerva' },
};
local siteNames = ['Vieta', 'Minerva'];

local ds = {
  prometheus: { type: 'prometheus', uid: '${datasource}' },
  loki: { type: 'loki', uid: '${loki}' },
  mixed: { type: 'datasource', uid: '-- Mixed --' },
  expression: { type: '__expr__', uid: '__expr__' },
  site(name): { type: 'prometheus', uid: sites[name].prometheus },
  siteLoki(name): { type: 'loki', uid: sites[name].loki },
};

// ['green', 80, 'orange', 90, 'red']: a base colour, then value/colour pairs
local steps(s) =
  [{ color: s[0], value: null }]
  + [{ value: s[i], color: s[i + 1] } for i in std.range(1, std.length(s) - 1) if i % 2 == 1];

local normalize(targets, instant, format) =
  std.mapWithIndex(
    function(i, t)
      { refId: letters[i] }
      + t
      + (if !std.objectHas(t, 'expr') || std.objectHas(t, 'instant') || std.objectHas(t, 'queryType') then {} else { instant: instant, range: !instant })
      + (if format == null || std.objectHas(t, 'format') || !std.objectHas(t, 'expr') then {} else { format: format }),
    targets
  );

local reduceLast = { reduceOptions: { calcs: ['lastNotNull'], fields: '', values: false } };

// o: the options every panel type shares; defaults, custom and options: the type's own settings
local panel(type, title, targets, o, defaults={}, custom=null, options={}) =
  local source = if o.ds != null then o.ds
  else if std.length(std.set([std.get(x, 'datasource', ds.prometheus).uid for x in targets])) > 1 then ds.mixed
  else std.get(targets[0], 'datasource', ds.prometheus);
  local fieldDefaults = defaults
                        + when(custom, function(c) { custom: c })
                        + when(o.unit, function(v) { unit: v })
                        + when(o.decimals, function(v) { decimals: v })
                        + when(o.min, function(v) { min: v })
                        + when(o.max, function(v) { max: v })
                        + when(o.noValue, function(v) { noValue: v })
                        + when(o.steps, function(s) { thresholds: { mode: 'absolute', steps: steps(s) } })
                        + when(o.mappings, function(v) { mappings: v });
  {
    type: type,
    title: title,
    datasource: source,
    targets: targets,
    gridPos: { w: o.w, h: o.h },
    options: options,
  }
  + (if fieldDefaults == {} && o.overrides == null then {} else { fieldConfig: { defaults: fieldDefaults } + when(o.overrides, function(v) { overrides: v }) })
  + when(o.desc, function(v) { description: v })
  + when(o.transform, function(v) { transformations: v });

local opts(o) = {
  ds: null,
  w: 12,
  h: 8,
  desc: null,
  unit: null,
  decimals: null,
  min: null,
  max: null,
  noValue: null,
  steps: null,
  mappings: null,
  overrides: null,
  transform: null,
} + o;

{
  ds: ds,
  steps: steps,

  // Targets. Panels number them A, B, … and choose instant or range unless a target sets it.
  q(expr, legend=null, ds=null, instant=null, format=null, refId=null, hide=null, interval=null)::
    { datasource: if ds == null then $.ds.prometheus else ds, expr: expr }
    + when(legend, function(v) { legendFormat: v })
    + when(instant, function(i) { instant: i, range: !i })
    + when(format, function(v) { format: v })
    + when(refId, function(v) { refId: v })
    + when(hide, function(v) { hide: v })
    + when(interval, function(v) { interval: v }),

  loki(expr, legend=null, ds=null, instant=false, refId=null)::
    { datasource: if ds == null then $.ds.loki else ds, expr: expr, queryType: if instant then 'instant' else 'range' }
    + when(legend, function(v) { legendFormat: v })
    + when(refId, function(v) { refId: v }),

  // Server-side expression over other targets, e.g. '$A + $B'
  math(expression, refId):: { datasource: ds.expression, refId: refId, type: 'math', expression: expression },

  // One target per site, named after it; expr is a string or a function of the site name.
  perSite(expr, names=siteNames, format=null, instant=null)::
    [
      $.q(if std.isFunction(expr) then expr(n) else expr, legend=n, ds=ds.site(n), format=format, instant=instant)
      for n in names
    ],

  // Value mappings, in order: [['1', 'up', 'green'], ['0', 'down', 'red']]; the colour is optional.
  valueMap(entries):: [{
    type: 'value',
    options: {
      [e[0]]: { text: e[1], index: i } + (if std.length(e) > 2 then { color: e[2] } else {})
      for i in std.range(0, std.length(entries) - 1)
      for e in [entries[i]]
    },
  }],
  upDown(up='up', down='down'):: $.valueMap([['1', up, 'green'], ['0', down, 'red']]),

  // Overrides: properties as { 'custom.cellOptions': {...}, unit: 's' }
  byName(name, props):: { matcher: { id: 'byName', options: name }, properties: [{ id: k, value: props[k] } for k in std.objectFields(props)] },
  byRef(refId, props):: { matcher: { id: 'byFrameRefID', options: refId }, properties: [{ id: k, value: props[k] } for k in std.objectFields(props)] },
  fixedColor(c):: { mode: 'fixed', fixedColor: c },
  thresholds(s):: { mode: 'absolute', steps: steps(s) },

  merge():: { id: 'merge', options: {} },
  // Label columns named in order get a capitalised header (switch_name: Switch name) unless rename names them
  organize(exclude=[], rename={}, order=[])::
    local label(f) = std.asciiLower(f) == f && std.length(std.findSubstr(' ', f)) == 0;
    {
      id: 'organize',
      options: {
        excludeByName: { [f]: true for f in exclude },
        renameByName: { [f]: std.asciiUpper(f[0]) + std.strReplace(f[1:], '_', ' ') for f in order if label(f) } + rename,
        indexByName: { [order[i]]: i for i in std.range(0, std.length(order) - 1) },
      },
    },
  joinByField(field, mode='outer'):: { id: 'joinByField', options: { byField: field, mode: mode } },

  stat(title,
       targets,
       unit='none',
       decimals=null,
       min=null,
       max=null,
       steps=['text'],
       mappings=null,
       overrides=null,
       transform=null,
       desc=null,
       noValue=null,
       color='value',
       text='value',
       graph=false,
       ds=null,
       w=4,
       h=4)::
    panel('stat', title, normalize(targets, true, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      min: min,
      max: max,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
      transform: transform,
    }), defaults={ color: { mode: 'thresholds' } }, options=reduceLast {
      colorMode: color,
      graphMode: if graph then 'area' else 'none',
      textMode: text,
      justifyMode: 'center',
      orientation: 'auto',
      wideLayout: true,
      showPercentChange: false,
    }),

  // legend: 'list', 'table' or 'hidden'. stack: 'normal' or 'percent'.
  ts(title,
     targets,
     unit=null,
     decimals=null,
     min=null,
     max=null,
     steps=null,
     mappings=null,
     overrides=null,
     transform=null,
     desc=null,
     noValue=null,
     stack=null,
     fill=null,
     step=false,
     bars=false,
     spanNulls=false,
     softMin=null,
     softMax=null,
     thresholdStyle=null,
     legend='list',
     placement='bottom',
     calcs=[],
     log=null,
     ds=null,
     w=12,
     h=8)::
    panel('timeseries', title, normalize(targets, false, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      min: min,
      max: max,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
      transform: transform,
    }), defaults={ color: { mode: 'palette-classic' } }, custom={
                                                                drawStyle: if bars then 'bars' else 'line',
                                                                lineInterpolation: if step then 'stepAfter' else 'linear',
                                                                lineWidth: 1,
                                                                fillOpacity: if fill != null then fill else if bars then 60 else if stack != null then 30 else 0,
                                                                gradientMode: 'none',
                                                                showPoints: 'never',
                                                                spanNulls: spanNulls,
                                                                stacking: { mode: if stack == null then 'none' else stack, group: 'A' },
                                                                thresholdsStyle: { mode: if thresholdStyle == null then 'off' else thresholdStyle },
                                                              } + when(softMin, function(v) { axisSoftMin: v }) + when(softMax, function(v) { axisSoftMax: v })
                                                              + when(log, function(v) { scaleDistribution: { type: 'log', log: v } }), options={
      legend: { showLegend: legend != 'hidden', displayMode: if legend == 'table' then 'table' else 'list', placement: placement, calcs: calcs },
      tooltip: { mode: 'multi', sort: 'desc' },
    }),

  // sort: ['column', true] sorts descending by that column
  table(title,
        targets,
        unit=null,
        decimals=null,
        min=null,
        max=null,
        steps=['text'],
        mappings=null,
        overrides=null,
        transform=null,
        desc=null,
        noValue=null,
        sort=null,
        ds=null,
        w=24,
        h=8)::
    panel('table', title, normalize(targets, true, 'table'), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      min: min,
      max: max,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
      transform: transform,
    }), defaults={ color: { mode: 'thresholds' } }, custom={
      align: 'auto',
      cellOptions: { type: 'auto' },
      // Grafana's default of 150px pushes the last columns of a narrow table out of view
      minWidth: 60,
    }, options={ showHeader: true, cellHeight: 'sm' } + when(sort, function(s) {
      // The sort column may be named before or after organize renames it
      local renamed = std.foldl(function(acc, t) acc + (if t.id == 'organize' then t.options.renameByName else {}), if transform == null then [] else transform, {}),
      sortBy: [{ displayName: std.get(renamed, s[0], s[0]), desc: s[1] }],
    })),

  timeline(title,
           targets,
           unit=null,
           decimals=null,
           steps=['text'],
           mappings=null,
           overrides=null,
           transform=null,
           desc=null,
           noValue=null,
           ds=null,
           w=12,
           h=4)::
    panel('state-timeline', title, normalize(targets, false, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
      transform: transform,
    }), defaults={ color: { mode: 'thresholds' } }, custom={ fillOpacity: 80, lineWidth: 0 }, options={
      showValue: 'never',
      mergeValues: true,
      alignValue: 'left',
      rowHeight: 0.8,
      legend: { showLegend: false },
      tooltip: { mode: 'single', sort: 'none' },
    }),

  // display: 'basic' or 'gradient'
  bargauge(title,
           targets,
           unit=null,
           decimals=null,
           min=null,
           max=null,
           steps=['green'],
           mappings=null,
           overrides=null,
           transform=null,
           desc=null,
           noValue=null,
           display='basic',
           names='left',
           ds=null,
           w=8,
           h=8)::
    panel('bargauge', title, normalize(targets, true, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      min: min,
      max: max,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
      transform: transform,
    }), defaults={ color: { mode: 'thresholds' } }, options=reduceLast {
      orientation: 'horizontal',
      displayMode: display,
      valueMode: 'color',
      namePlacement: names,
      showUnfilled: true,
      sizing: 'auto',
    }),

  gauge(title,
        targets,
        unit=null,
        decimals=null,
        min=null,
        max=null,
        steps=['green'],
        mappings=null,
        overrides=null,
        desc=null,
        noValue=null,
        ds=null,
        w=6,
        h=6)::
    panel('gauge', title, normalize(targets, true, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      min: min,
      max: max,
      noValue: noValue,
      steps: steps,
      mappings: mappings,
      overrides: overrides,
    }), defaults={ color: { mode: 'thresholds' } }, options=reduceLast {
      showThresholdMarkers: true,
      showThresholdLabels: false,
      orientation: 'auto',
      sizing: 'auto',
    }),

  pie(title, targets, unit=null, decimals=null, overrides=null, desc=null, ds=null, w=6, h=8)::
    panel('piechart', title, normalize(targets, true, null), opts({
      ds: ds,
      w: w,
      h: h,
      desc: desc,
      unit: unit,
      decimals: decimals,
      overrides: overrides,
    }), defaults={ color: { mode: 'palette-classic' } }, options=reduceLast {
      pieType: 'donut',
      displayLabels: [],
      legend: { displayMode: 'table', placement: 'right', showLegend: true, values: ['value', 'percent'] },
      tooltip: { mode: 'single' },
    }),

  logs(title, targets, desc=null, ds=null, w=24, h=10)::
    panel('logs', title, normalize(targets, false, null), opts({ ds: ds, w: w, h: h, desc: desc }), options={
      showTime: true,
      wrapLogMessage: true,
      sortOrder: 'Descending',
      enableLogDetails: true,
      dedupStrategy: 'none',
      prettifyLogMessage: false,
    }),

  row(title):: { type: 'row', title: title, collapsed: false },

  // Panels of one width on top of each other, in one slot of the layout
  stack(panels):: {
    type: 'stack',
    panels: panels,
    gridPos: { w: panels[0].gridPos.w, h: std.foldl(function(s, p) s + p.gridPos.h, panels, 0) },
  },

  // Left to right, wrapping at 24 columns; a row starts a new line.
  layout(items)::
    local place(acc, item) =
      if item.type == 'row' then
        local y = acc.y + acc.maxh;
        acc { panels+: [item { gridPos: { x: 0, y: y, w: 24, h: 1 } }], x: 0, y: y + 1, maxh: 0 }
      else
        local w = item.gridPos.w;
        local h = item.gridPos.h;
        local wrap = acc.x + w > 24;
        local x = if wrap then 0 else acc.x;
        local y = if wrap then acc.y + acc.maxh else acc.y;
        local placed =
          if item.type == 'stack' then
            std.foldl(
              function(s, p) s { panels+: [p { gridPos+: { x: x, y: s.y } }], y: s.y + p.gridPos.h },
              item.panels,
              { panels: [], y: y }
            ).panels
          else [item { gridPos+: { x: x, y: y } }];
        acc { panels+: placed, x: x + w, y: y, maxh: if wrap then h else std.max(acc.maxh, h) };
    local panels = std.foldl(place, items, { panels: [], x: 0, y: 0, maxh: 0 }).panels;
    std.mapWithIndex(function(i, p) p { id: i + 1 }, panels),

  siteVar():: {
    name: 'site',
    label: 'Site',
    type: 'custom',
    query: std.join(',', siteNames),
    current: { text: siteNames[0], value: siteNames[0] },
    options: [{ text: n, value: n, selected: n == siteNames[0] } for n in siteNames],
    hide: 0,
    includeAll: false,
    multi: false,
  },
  // Hidden datasource variables: site is a site name or '${site}'
  promVar(site='${site}'):: self.dsVar('datasource', 'prometheus', '/^%s Prometheus$/' % site),
  lokiVar(site='${site}'):: self.dsVar('loki', 'loki', '/^%s Loki$/' % site),
  dsVar(name, type, regex):: {
    name: name,
    type: 'datasource',
    query: type,
    regex: regex,
    hide: 2,
    refresh: 1,
    current: {},
    options: [],
    includeAll: false,
    multi: false,
  },
  queryVar(name, query, label=null, all=true, multi=true, allValue=null, regex=null, hide=0, refresh=2, sort=1)::
    {
      name: name,
      type: 'query',
      datasource: $.ds.prometheus,
      query: { query: query, refId: name },
      definition: query,
      hide: hide,
      refresh: refresh,
      sort: sort,
      includeAll: all,
      multi: multi,
      current: if all then { text: 'All', value: '$__all' } else {},
      options: [],
    }
    + when(label, function(l) { label: l })
    + when(allValue, function(a) { allValue: a })
    + when(regex, function(r) { regex: r }),

  dashboard(title, uid, tags, panels, vars=[], time='now-24h', refresh='1m', desc=null):: {
    title: title,
    uid: uid,
    tags: tags,
    schemaVersion: 42,
    timezone: 'browser',
    editable: true,
    graphTooltip: 1,
    time: { from: time, to: 'now' },
    links: $.links,
    templating: { list: vars },
    panels: $.layout(panels),
  } + when(desc, function(v) { description: v }) + when(refresh, function(v) { refresh: v }),

  links:: [
    {
      type: 'dashboards',
      title: f[0],
      tags: [f[1]],
      asDropdown: true,
      keepTime: true,
      includeVars: false,
      targetBlank: false,
      icon: 'external link',
      tooltip: '',
      url: '',
    }
    for f in [['Homelab', 'homelab'], ['Clusters', 'clusters'], ['Vieta', 'vieta'], ['Minerva', 'minerva'], ['FPLNET', 'fplnet'], ['Hausnetz', 'hausnetz']]
  ],
}
