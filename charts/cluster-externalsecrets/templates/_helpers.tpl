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

{{/* Namespace of the Bitwarden bridge */}}
{{- define "cluster-externalsecrets.bitwardenNamespace" -}}
{{- .Values.bitwarden.namespace | default (include "cluster-externalsecrets.namespace" .) -}}
{{- end -}}

{{/* Name of the CA ConfigMap of the Bitwarden bridge */}}
{{- define "cluster-externalsecrets.bitwardenCaName" -}}
{{- .Values.bitwarden.ca.configMap | default (printf "%s-ca" .Values.bitwarden.name) -}}
{{- end -}}

{{/* Image of the Bitwarden bridge */}}
{{- define "cluster-externalsecrets.bitwardenImage" -}}
{{- if and .Values.bitwarden.build.enabled .Values.bitwarden.build.outputImage -}}
{{- .Values.bitwarden.build.outputImage -}}
{{- else if .Values.bitwarden.build.enabled -}}
{{- printf "image-registry.openshift-image-registry.svc:5000/%s/%s:%s" (include "cluster-externalsecrets.bitwardenNamespace" .) .Values.bitwarden.name (toString .Values.bitwarden.build.cliVersion) -}}
{{- else -}}
{{- required "bitwarden.image is required unless bitwarden.build.enabled" .Values.bitwarden.image -}}
{{- end -}}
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
{{- if .bitwarden }}{{- if .bitwarden.enabled }}
   bitwarden : enabled ({{ .bitwarden.name }}, secret {{ .bitwarden.secretName }})
{{- end }}{{- end }}
{{- end -}}
