{{- define "senketsu.validate" -}}
{{- $v := .Values }}
{{- $cloud := and (not $v.migration.enabled) (eq $v.target "aws" "gcp") }}
{{- if and $v.autoscaling.enabled (not $cloud) }}
  {{- fail "Autoscaling requires an AWS or GCP runtime Deployment" }}
{{- end }}
{{- $secrets := list $v.postgres.runtimeSecret $v.postgres.ownerSecret $v.tls.edgeSecret $v.tls.secretName }}
{{- $maps := list .Release.Name }}
{{- $bindings := list }}
{{- if $v.split.enabled }}
  {{- if or (not $cloud) $v.autoscaling.enabled (ne (int $v.replicas) 1) }}
    {{- fail "Split workloads require AWS or GCP runtime Deployments with per-workload fixed replicas" }}
  {{- end }}
  {{- if or (hasKey $v "identity") (hasKey $v "bindings") }}
    {{- fail "Split workloads cannot use shared identity or bindings" }}
  {{- end }}
  {{- $maps = list }}
  {{- $identities := list }}
  {{- $images := list (last (splitList "@" $v.images.storefront)) }}
  {{- $key := ternary "roleArn" "serviceAccount" (eq $v.target "aws") }}
  {{- range $component := list "api" "worker" }}
    {{- $config := index $v.split $component }}
    {{- if or (ne (len $config.identity) 1) (not (index $config.identity $key)) }}
      {{- fail "Split workloads require exactly one target-specific provider identity each" }}
    {{- end }}
    {{- $identity := lower (index $config.identity $key) }}
    {{- $identities = append $identities (regexReplaceAll "/.*/" $identity "/") }}
    {{- $images = append $images (last (splitList "@" (required "Missing split image" $config.image))) }}
    {{- $maps = append $maps (printf "%s-%s" $.Release.Name $component) }}
    {{- $secrets = append $secrets (required "Missing split PostgreSQL secret" $config.postgresSecret) }}
    {{- $bindings = append $bindings $config.bindings }}
  {{- end }}
  {{- if or (ne (len (uniq $identities)) 2) (ne (len (uniq $images)) 3) }}
    {{- fail "Split workloads require distinct provider identities and dedicated entry images" }}
  {{- end }}
  {{- if eq $v.split.api.bindings.name $v.split.worker.bindings.name }}
    {{- fail "Split workloads require distinct binding maps" }}
  {{- end }}
{{- else if or (hasKey $v.split "api") (hasKey $v.split "worker") }}
  {{- fail "Split workload settings require split.enabled" }}
{{- else if $cloud }}
  {{- $bindings = list $v.bindings }}
{{- end }}
{{- range $binding := $bindings }}
  {{- if or (not $binding.name) (not (eq $binding.kind "Secret" "ConfigMap")) }}
    {{- fail "Bindings require an external Secret or ConfigMap" }}
  {{- end }}
  {{- if eq $binding.kind "Secret" }}
    {{- $secrets = append $secrets $binding.name }}
  {{- else if has $binding.name $maps }}
    {{- fail "Bindings and provider configuration must use distinct ConfigMaps" }}
  {{- end }}
{{- end }}
{{- if ne (len $secrets) (len (uniq $secrets)) }}
  {{- fail "PostgreSQL identities, edge, server TLS and bindings must use distinct Secrets" }}
{{- end }}
{{- end }}
