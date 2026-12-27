{{- define "senketsu.labels" -}}
app.kubernetes.io/name: senketsu
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/component: {{ ternary "migration" "storefront" .Values.migration.enabled }}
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

{{- define "senketsu.role" -}}
{{ ternary "senketsu_owner" "senketsu_app" .Values.migration.enabled }}
{{- end }}
