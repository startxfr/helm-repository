{{/* vim: set filetype=mustache: */}}

{{/* Common labels */}}
{{- define "etcd-backup.labels" -}}
{{ include "startx.labelsInfra" . }}
app.kubernetes.io/instance: {{ include "startx.appNameVersion" . | quote }}
app: etcd
component: backup
{{- end -}}

{{/* Common annotations */}}
{{- define "etcd-backup.annotations" -}}
{{ include "startx.annotationsInfra" . }}
{{- end -}}

{{/* Resolve the S3 credentials secret name (inline default or user override) */}}
{{- define "etcd-backup.s3SecretName" -}}
{{- if .Values.etcdBackup.s3_secret.secretName -}}
{{ .Values.etcdBackup.s3_secret.secretName }}
{{- else -}}
etcd-backup-s3
{{- end -}}
{{- end -}}

{{/* "true" when the resources shared by the backup CronJob and by the restore preparation are needed:
     the service account and its privileged SCC, the S3 settings, the S3 keys and the CA bundle */}}
{{- define "etcd-backup.shared" -}}
{{- if or .Values.etcdBackup.enabled (.Values.etcdRestore | default dict).enabled -}}true{{- end -}}
{{- end -}}

{{/* Image reference: repository:tag, and @digest when image.digest is set (the digest is what is pulled, the tag is for the reader) */}}
{{- define "etcd-backup.image" -}}
{{- $image := printf "%s:%s" .Values.etcdBackup.image.repository (.Values.etcdBackup.image.tag | default "latest") -}}
{{- if .Values.etcdBackup.image.digest }}{{- $image = printf "%s@%s" $image .Values.etcdBackup.image.digest -}}{{- end -}}
{{- $image -}}
{{- end -}}

{{/* Name of the mc alias of the object store. The backup script of the image only uses s3_region as this local name,
     and mc refuses an alias that is empty or does not match ^[a-zA-Z][a-zA-Z0-9-_]*$ : a valid s3_region is kept as it
     is, the refused characters are replaced by "-" and an empty value becomes "backup" */}}
{{- define "etcd-backup.s3Alias" -}}
{{- $alias := regexReplaceAll "[^a-zA-Z0-9_-]" (.Values.etcdBackup.s3_region | default "backup" | toString) "-" -}}
{{- if not (regexMatch "^[a-zA-Z]" $alias) }}{{- $alias = printf "s3-%s" $alias -}}{{- end -}}
{{- $alias -}}
{{- end -}}

{{/* Retention mode: lifecycle (expiration rule set on the bucket by the backup script of the image, the historical
     behavior), prune (old backups deleted by the job itself) or none */}}
{{- define "etcd-backup.retentionMode" -}}
{{- $mode := .Values.etcdBackup.retention_mode | default "lifecycle" | toString -}}
{{- if not (has $mode (list "lifecycle" "prune" "none")) -}}
{{- fail (printf "cluster-etcdbackup: etcdBackup.retention_mode must be lifecycle, prune or none (got %q)" $mode) -}}
{{- end -}}
{{- $mode -}}
{{- end -}}

{{/* "true" when the backups are encrypted on the node before the upload (etcdBackup.encryption.enabled). The public
     key is checked here as far as a template can; the job checks on the node, before any snapshot, that it can
     encrypt for it */}}
{{- define "etcd-backup.encryption" -}}
{{- $encryption := .Values.etcdBackup.encryption | default dict -}}
{{- if $encryption.enabled -}}
{{- $key := $encryption.publicKey | default "" | toString -}}
{{- if contains "PRIVATE KEY" $key -}}
{{- fail "cluster-etcdbackup: etcdBackup.encryption.publicKey holds a private key: only the public key goes in the values, the private key never goes in the cluster nor in a values file" -}}
{{- end -}}
{{- if not (contains "-----BEGIN PUBLIC KEY-----" $key) -}}
{{- fail "cluster-etcdbackup: etcdBackup.encryption.enabled needs etcdBackup.encryption.publicKey, an RSA public key in PEM format (-----BEGIN PUBLIC KEY-----)" -}}
{{- end -}}
{{- if eq (include "etcd-backup.retentionMode" .) "lifecycle" -}}
{{- fail "cluster-etcdbackup: etcdBackup.encryption.enabled needs etcdBackup.retention_mode prune or none: with lifecycle, the backup script of the image uploads the files itself, before anything can encrypt them" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/* Summary note */}}
{{- define "etcd-backup.notes" -}}
-- Etcd Backup ---------------------
{{- if .etcdBackup }}{{- if .etcdBackup.enabled }}
    namespace : {{ .etcdBackup.namespace | default "etcd-backup" }}
     schedule : {{ .etcdBackup.schedule }}
       bucket : {{ .etcdBackup.s3_bucket_name }} ({{ .etcdBackup.s3_region }})
     endpoint : {{ .etcdBackup.s3_endpoint }}
     retention : {{ .etcdBackup.keep_days }}d / {{ .etcdBackup.keep_count }} count ({{ .etcdBackup.retention_mode | default "lifecycle" }})
   encryption : {{ if (.etcdBackup.encryption | default dict).enabled }}on the node, before the upload{{ else }}off{{ end }}
     alerting : {{ if .etcdBackup.alerting.enabled }}{{ .etcdBackup.alerting.noBackupForHours }}h{{ else }}off{{ end }}
        S3 CA : {{ if .etcdBackup.useS3Ca }}custom{{ else }}system{{ end }}
{{- end }}{{- end }}
{{- if .etcdRestore }}{{- if .etcdRestore.enabled }}
-- Etcd Restore --------------------
       backup : {{ .etcdRestore.backup | default "latest" }}
         node : {{ .etcdRestore.node | default "any control plane node" }}
    directory : {{ .etcdRestore.directory | default "/home/core/assets/etcd-restore" }}
{{- end }}{{- end }}
{{- end -}}
