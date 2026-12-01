{{/* vim: set filetype=mustache: */}}

{{/* STARTX Cluster config helpers */}}

{{/* Common labels */}}
{{- define "cluster-bitwarden.labels" -}}
{{ include "startx.labelsInfra" . }}
app.kubernetes.io/instance: {{ include "startx.appNameVersion" . | quote }}
{{- end -}}

{{/* Common cluster-bitwarden annotations */}}
{{- define "cluster-bitwarden.annotations" -}}
{{ include "startx.annotationsInfra" . }}
{{- end -}}

{{/* Namespace of the bridge (default: the project namespace) */}}
{{- define "cluster-bitwarden.namespace" -}}
{{- .Values.bitwarden.namespace | default .Values.project.project.name | default "default-bitwarden" -}}
{{- end -}}

{{/* Name of the entrypoint ConfigMap of the bridge */}}
{{- define "cluster-bitwarden.entrypointName" -}}
{{- .Values.bitwarden.entrypointConfigMap | default (printf "%s-entrypoint" .Values.bitwarden.name) -}}
{{- end -}}

{{/* Name of the Service of the bridge */}}
{{- define "cluster-bitwarden.serviceName" -}}
{{- .Values.bitwarden.serviceName | default .Values.bitwarden.name -}}
{{- end -}}

{{/* Name of the ingress NetworkPolicy of the bridge */}}
{{- define "cluster-bitwarden.networkPolicyName" -}}
{{- .Values.bitwarden.networkPolicy.name | default (printf "allow-eso-to-%s" .Values.bitwarden.name) -}}
{{- end -}}

{{/* Name of the CA ConfigMap of the bridge */}}
{{- define "cluster-bitwarden.caName" -}}
{{- .Values.bitwarden.ca.configMap | default (printf "%s-ca" .Values.bitwarden.name) -}}
{{- end -}}

{{/* Image of the bridge */}}
{{- define "cluster-bitwarden.image" -}}
{{- if and .Values.bitwarden.build.enabled .Values.bitwarden.build.outputImage -}}
{{- .Values.bitwarden.build.outputImage -}}
{{- else if .Values.bitwarden.build.enabled -}}
{{- printf "image-registry.openshift-image-registry.svc:5000/%s/%s:%s" (include "cluster-bitwarden.namespace" .) .Values.bitwarden.name (toString .Values.bitwarden.build.cliVersion) -}}
{{- else -}}
{{- required "bitwarden.image is required unless bitwarden.build.enabled" .Values.bitwarden.image -}}
{{- end -}}
{{- end -}}

{{/* Common bridge note */}}
{{- define "cluster-bitwarden.notes" -}}
-- Bitwarden bridge ----------------
{{- if .bitwarden }}{{- if .bitwarden.enabled }}
      bridge : enabled ({{ .bitwarden.name }}, port {{ .bitwarden.port }}, secret {{ .bitwarden.secretName }})
{{- if .bitwarden.build.enabled }}
       build : enabled (Bitwarden CLI {{ .bitwarden.build.cliVersion }})
{{- end }}
{{- if .bitwarden.stores.enabled }}
      stores : enabled ({{ len .bitwarden.stores.list }} webhook ClusterSecretStore(s) listed)
{{- end }}
{{- end }}{{- end }}
{{- end -}}
