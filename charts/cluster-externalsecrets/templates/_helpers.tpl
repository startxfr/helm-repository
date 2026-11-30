{{/* vim: set filetype=mustache: */}}

{{/* STARTX Cluster config helpers */}}

{{/* Common labels */}}
{{- define "cluster-externalsecrets.labels" -}}
{{ include "startx.labelsInfra" . }}
app.kubernetes.io/instance: {{ include "startx.appNameVersion" . | quote }}
{{- end -}}

{{/* Common cluster-externalsecrets annotations */}}
{{- define "cluster-externalsecrets.annotations" -}}
{{ include "startx.annotationsInfra" . }}
{{- end -}}

{{/* Namespace of the project (namespace of the operator) */}}
{{- define "cluster-externalsecrets.namespace" -}}
{{- .Values.project.project.name | default "external-secrets-operator" -}}
{{- end -}}

{{/* Hook annotations of the main resources */}}
{{- define "cluster-externalsecrets.hookAnnotations" -}}
helm.sh/hook: post-install,post-upgrade
helm.sh/hook-weight: "10"
helm.sh/hook-delete-policy: hook-failed
argocd.argoproj.io/hook: PostSync
argocd.argoproj.io/hook-delete-policy: HookFailed
{{- end -}}

{{/* Common operator note */}}
{{- define "cluster-externalsecrets.notes" -}}
-- External Secrets ----------------
{{- if .externalsecrets_config }}{{- if .externalsecrets_config.enabled }}
      config : enabled (ExternalSecretsConfig cluster)
{{- end }}{{- end }}
{{- if .externalsecrets_stores }}{{- if .externalsecrets_stores.enabled }}
      stores : enabled ({{ len .externalsecrets_stores.list }} ClusterSecretStore(s))
{{- end }}{{- end }}
{{- end -}}
