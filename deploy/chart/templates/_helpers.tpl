{{- define "senketsu.render" -}}
{{- $root := .root }}
{{- $v := $root.Values }}
{{- $migration := $v.migration.enabled }}
{{- $components := list (ternary "migration" "storefront" $migration) }}
{{- if $v.split.enabled }}
  {{- $components = list "api" "worker" }}
{{- end }}
{{- range $component := $components }}
  {{- $name := $root.Release.Name }}
  {{- $role := ternary "senketsu_owner" "senketsu_app" $migration }}
  {{- $config := dict "image" $v.images.storefront "replicas" $v.replicas "identity" $v.identity "bindings" $v.bindings
        "postgresSecret" (ternary $v.postgres.ownerSecret $v.postgres.runtimeSecret $migration) }}
  {{- if $v.split.enabled }}
    {{- $name = printf "%s-%s" $name $component }}
    {{- $role = printf "senketsu_%s" $component }}
    {{- $config = index $v.split $component }}
  {{- end }}
  {{- $context := dict "Release" $root.Release "Values" $v "Files" $root.Files
        "component" $component "name" $name "role" $role "config" $config
        "edge" (and (not $migration) (ne $component "worker")) }}
  {{- with include $.template $context | trim }}
---
{{ . }}
  {{- end }}
{{- end }}
{{- end }}

{{- define "senketsu.labels" -}}
app.kubernetes.io/name: senketsu
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{- define "senketsu.restricted" -}}
securityContext:
  runAsUser: {{ . }}
  runAsGroup: {{ . }}
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop: [ALL]
{{- end }}
