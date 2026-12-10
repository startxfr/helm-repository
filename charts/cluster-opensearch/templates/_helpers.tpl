{{/* vim: set filetype=mustache: */}}

{{/* STARTX Cluster config helpers */}}

{{/* Common labels */}}
{{- define "cluster-opensearch.labels" -}}
{{ include "startx.labelsInfra" . }}
app.kubernetes.io/instance: {{ include "startx.appNameVersion" . | quote }}
{{- end -}}

{{/* Common cluster-opensearch annotations */}}
{{- define "cluster-opensearch.annotations" -}}
{{ include "startx.annotationsInfra" . }}
{{- end -}}

{{/* Name of the SCC (the Role of the namespaces gives access to this one) */}}
{{- define "cluster-opensearch.sccName" -}}
{{- .Values.serviceAccountBindings.sccName | default .Values.scc.name -}}
{{- end -}}

{{/* Common cluster-opensearch note */}}
{{- define "cluster-opensearch.notes" -}}
-- OpenSearch ------------------------
{{- if .operator }}{{- if .operator.enabled }}
     operator : enabled (opensearch-operator {{ .context.version | default "" }})
{{- end }}{{- end }}
{{- if .scc }}{{- if .scc.enabled }}
          scc : {{ .scc.name }}
{{- end }}{{- end }}
{{- if .tuned }}{{- if .tuned.enabled }}
        tuned : {{ .tuned.name }} (vm.max_map_count={{ .tuned.maxMapCount }} on nodes labelled {{ .tuned.nodeLabel }})
{{- end }}{{- end }}
{{- if .serviceAccountBindings }}{{- if .serviceAccountBindings.enabled }}
     bindings : {{ .serviceAccountBindings.serviceAccount }} in {{ join ", " .serviceAccountBindings.namespaces }}
{{- end }}{{- end }}
{{- end -}}
