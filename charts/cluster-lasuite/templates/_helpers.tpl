{{/* vim: set filetype=mustache: */}}

{{/* STARTX Cluster config helpers */}}

{{/* Common labels */}}
{{- define "cluster-lasuite.labels" -}}
{{ include "startx.labelsInfra" . }}
app.kubernetes.io/instance: {{ include "startx.appNameVersion" . | quote }}
{{- end -}}

{{/* Common cluster-lasuite annotations */}}
{{- define "cluster-lasuite.annotations" -}}
{{ include "startx.annotationsInfra" . }}
{{- end -}}

{{/* Common cluster-lasuite note */}}
{{- define "cluster-lasuite.notes" -}}
-- La Suite numerique ----------------
{{- if .catalogSource }}{{- if .catalogSource.enabled }}
      catalog : {{ .catalogSource.name }} in {{ .catalogSource.namespace }} ({{ .catalogSource.image }})
{{- end }}{{- end }}
{{- if .operator }}{{- if .operator.enabled }}
     operator : {{ .operator.subscription.name }} {{ .operator.subscription.version }} (channel {{ .operator.subscription.operator.channel }}, AllNamespaces)
{{- end }}{{- end }}
{{- if .suitePlatform }}{{- if .suitePlatform.enabled }}
     platform : {{ .suitePlatform.name }} (namespace {{ .suitePlatform.spec.namespace }})
{{- end }}{{- end }}
{{- if .suite }}{{- if .suite.enabled }}
        suite : {{ .suite.name }} (release {{ .suite.spec.version }})
{{- end }}{{- end }}
{{- end -}}
