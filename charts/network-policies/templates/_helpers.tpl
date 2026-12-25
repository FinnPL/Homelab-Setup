{{/* Egress to kube-dns through Cilium's DNS proxy, needed by any pod with toFQDNs rules. */}}
{{- define "np.dnsProxy" -}}
- toEndpoints:
    - matchLabels:
        io.kubernetes.pod.namespace: kube-system
        k8s-app: kube-dns
  toPorts:
    - ports:
        - port: "53"
          protocol: ANY
      rules:
        dns:
          - matchPattern: "*"
{{- end }}

{{- define "np.toApiserver" -}}
- toEntities:
    - kube-apiserver
  toPorts:
    - ports:
        - port: "6443"
          protocol: TCP
{{- end }}

{{/* Calls through the Gateway by public name: the LB IP for the datapath, and each route backend for Envoy.
     Call as (dict "root" $ "via" (list "authentik" ...)), names from .Values.gatewayBackends. */}}
{{- define "np.toGateway" -}}
- toCIDR:
    - {{ (index .root.Values.inventory .root.Values.site).vlans.services.loadBalancerIPs.gateway }}/32
  toPorts:
    - ports:
        - port: "443"
          protocol: TCP
{{- range .via }}
{{- $b := index $.root.Values.gatewayBackends . }}
- toEndpoints:
    - matchLabels:
        io.kubernetes.pod.namespace: {{ $b.namespace }}
        {{- toYaml $b.labels | nindent 8 }}
  toPorts:
    - ports:
        - port: {{ $b.port | quote }}
          protocol: TCP
{{- end }}
{{- end }}

{{/* Admission webhooks: in tunnel mode the API server's calls arrive from the control plane's router IP, identity remote-node. */}}
{{- define "np.fromApiserver" -}}
- fromEntities:
    - kube-apiserver
    - remote-node
  toPorts:
    - ports:
      {{- range . }}
        - port: {{ . | quote }}
          protocol: TCP
      {{- end }}
{{- end }}

{{- define "np.fromGateway" -}}
- fromEntities:
    - ingress
  toPorts:
    - ports:
      {{- range . }}
        - port: {{ . | quote }}
          protocol: TCP
      {{- end }}
{{- end }}

{{- define "np.fromPrometheus" -}}
- fromEndpoints:
    - matchLabels:
        io.kubernetes.pod.namespace: monitoring
        app.kubernetes.io/name: prometheus
  toPorts:
    - ports:
      {{- range . }}
        - port: {{ . | quote }}
          protocol: TCP
      {{- end }}
{{- end }}

{{/* Every pod in the namespace may reach the API server (operators, their jobs and hooks; RBAC is the control there). */}}
{{- define "np.namespaceApiserver" -}}
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: apiserver
  namespace: {{ . }}
spec:
  endpointSelector: {}
  egress:
    {{- include "np.toApiserver" . | nindent 4 }}
{{- end }}

{{/* App pods to the CNPG poolers; each database has its own credentials. */}}
{{- define "np.toPooler" -}}
- toEndpoints:
    - matchLabels:
        io.kubernetes.pod.namespace: cnpg-system
        cnpg.io/podRole: pooler
  toPorts:
    - ports:
        - port: "5432"
          protocol: TCP
{{- end }}

{{/* Every FPLNET router's loopback as a /128. */}}
{{- define "np.routerLoopbacks" -}}
{{- $edges := list }}
{{- $gateways := list }}
{{- range $name, $r := .Values.inventory.fplnet.routers }}
{{- if $r.prefix }}{{ $edges = append $edges $r.loopback }}{{ else }}{{ $gateways = append $gateways $r.loopback }}{{ end }}
{{- end }}
{{- range concat (sortAlpha $edges) (sortAlpha $gateways) }}
- {{ . }}/128
{{- end }}
{{- end }}

{{/* The other sites' NodePorts over the site link (fplnet/nixos/modules/site-link.nix), which admits every node of
     this site. Call as (dict "root" $ "services" (list "prometheus" ...)). */}}
{{- define "np.toSiteLink" -}}
{{- $self := .root.Values.site }}
{{- range $name, $far := .root.Values.inventory }}
{{- if and (ne $name $self) (ne $name "fplnet") }}
{{- range $svc := $.services }}
{{- $s := index $far $svc | default dict }}
{{- if $s.nodePort }}
- toCIDR:
    - {{ (index $far.hosts $s.host).ipv4 }}/32
  toPorts:
    - ports:
        - port: "{{ $s.nodePort }}"
          protocol: TCP
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* The site's FPLNET gateway as a /32: the gw1 router whose uplink is in the site's Athena (as vieta/01-network/static_hosts.tf
     finds them). The site link masquerades the other site's flows to it. The match is on the first three octets of the
     Athena network, a /24 at both sites; another prefix length matches nothing, and the callers then render no rule. */}}
{{- define "np.siteLinkGateway" -}}
{{- $athena := (index .Values.inventory .Values.site).vlans.athena.network }}
{{- $octets := regexReplaceAll "[0-9]+/24$" $athena "" }}
{{- range $name, $r := .Values.inventory.fplnet.routers }}
{{- if and (hasPrefix "gw1-" $name) (ne $octets $athena) (hasPrefix $octets $r.uplink.v4) }}
- {{ first (splitList "/" $r.uplink.v4) }}/32
{{- end }}
{{- end }}
{{- end }}
