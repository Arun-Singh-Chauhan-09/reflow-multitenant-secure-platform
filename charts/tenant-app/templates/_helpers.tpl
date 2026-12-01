{{- define "tenant-app.labels" -}}
app.kubernetes.io/name: tenant-events
app.kubernetes.io/part-of: reflow-platform
reflow.dev/tenant: {{ .Values.tenant.id | quote }}
reflow.dev/tier: {{ .Values.tenant.tier | quote }}
{{- end }}

{{- define "tenant-app.selector" -}}
app.kubernetes.io/name: tenant-events
reflow.dev/tenant: {{ .Values.tenant.id | quote }}
{{- end }}
