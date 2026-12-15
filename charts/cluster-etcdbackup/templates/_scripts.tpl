{{/* vim: set filetype=mustache: */}}

{{/*
Shell scripts of the backup and restore containers, included in the command of the two CronJobs.
They are plain bash without any template action: every setting comes from an environment variable.
They need what the image of the chart ships: bash, coreutils, jq and the MinIO client (mcli).
*/}}

{{/* Shared by the two scripts: log format and list of the backups of the bucket (one line per backup folder) */}}
{{- define "etcd-backup.script.common" -}}
# --- shared by the backup and the restore scripts of this chart ---------------------------------------
sx_target="${OCP_BACKUP_S3_NAME}/${OCP_BACKUP_S3_BUCKET}"
# Name of the folders that the backup script of the image creates in the bucket (OCP_BACKUP_DIRNAME).
sx_name_re='^etcd-backup-[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'

sx_log() { printf '[etcd-backup] %s\n' "$*"; }

# sx_backups : one line per backup folder of the bucket, most recent first, tab separated :
#   epoch, folder, complete|incomplete, size of the snapshot, size of the static resources, both file names.
# A backup is complete when its folder holds exactly one snapshot and one static resources archive, which is
# what cluster-restore.sh needs. Anything else in the bucket is ignored.
sx_backups() {
  local listing table name state snap_size res_size snap res epoch
  if ! listing=$(mcli ls --recursive --json "${sx_target}/"); then
    printf '%s\n' "${listing}" >&2
    return 1
  fi
  table=$(printf '%s\n' "${listing}" | jq -s -r --arg re "${sx_name_re}" '
    [ .[]
      | select(.type == "file" and .isDeleteMarker != true and (.key | type) == "string")
      | (.key | split("/")) as $path
      | select(($path | length) == 2 and ($path[0] | test($re)))
      | { folder: $path[0], file: $path[1], size: (.size // 0) } ]
    | group_by(.folder)[]
    | map(select(.file | test("^snapshot.*\\.db$"))) as $snap
    | map(select(.file | test("^static_kuberesources.*\\.tar\\.gz$"))) as $res
    | [ .[0].folder,
        (if ($snap | length) == 1 and ($res | length) == 1 then "complete" else "incomplete" end),
        (($snap[0].size // 0) | tostring),
        (($res[0].size // 0) | tostring),
        ($snap[0].file // "-"),
        ($res[0].file // "-") ]
    | @tsv') || return 1
  while IFS=$'\t' read -r name state snap_size res_size snap res; do
    if [ -z "${name}" ]; then continue; fi
    if ! epoch=$(date -d "${name#etcd-backup-}" +%s 2>/dev/null); then continue; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${epoch}" "${name}" "${state}" "${snap_size}" "${res_size}" "${snap}" "${res}"
  done <<< "${table}" | LC_ALL=C sort -t $'\t' -k1,1nr -k2,2r
}
{{- end -}}

{{/* Backup: runs the backup script of the image, then applies keep_pending and retention_mode: prune.
     The snapshot, the upload and the lifecycle rule stay the work of the script of the image */}}
{{- define "etcd-backup.script.backup" -}}
# --- backup : the script of the image does the snapshot, the upload and, in lifecycle mode, the rule ---
sx_mode="${SX_RETENTION_MODE:-lifecycle}"
sx_keep_pending="${SX_KEEP_PENDING:-0}"
sx_node="${SX_NODE_NAME:-unknown}"
sx_pending_dir=/host/var/tmp/etcd-backup

case "${sx_mode}" in
  lifecycle|prune|none) ;;
  *) sx_log "ERROR etcdBackup.retention_mode must be lifecycle, prune or none (got '${sx_mode}')"; exit 1 ;;
esac
case "${sx_keep_pending}" in
  ''|*[!0-9]*) sx_log "ERROR etcdBackup.keep_pending must be a number (got '${sx_keep_pending}')"; exit 1 ;;
esac

# Folders of the node that hold a snapshot : backups that a previous run took but could not upload.
sx_pending() {
  local dir file
  for dir in "${sx_pending_dir}"/etcd-backup-*/; do
    for file in "${dir}"snapshot*.db; do
      if [ -f "${file}" ]; then printf '%s\n' "${dir%/}"; break; fi
    done
  done
}

# sx_prune : retention done by this job (retention_mode: prune), for an object store without the S3 lifecycle
# API or a bucket that holds other data. Only the folders named like a backup are deleted.
sx_prune() {
  local days="${OCP_BACKUP_KEEP_DAYS:-0}" count="${OCP_BACKUP_KEEP_COUNT:-0}"
  local table limit epoch name state rest rank=0 oldest_kept="" failed=0
  local -a doomed=()
  local -A present=()
  case "${days}" in ''|*[!0-9]*) sx_log "ERROR etcdBackup.keep_days must be a number (got '${days}')"; return 1 ;; esac
  case "${count}" in ''|*[!0-9]*) sx_log "ERROR etcdBackup.keep_count must be a number (got '${count}')"; return 1 ;; esac
  if [ "${days}" -eq 0 ] && [ "${count}" -eq 0 ]; then
    sx_log "retention : keep_days and keep_count are 0, nothing is deleted"
    return 0
  fi
  if ! table=$(sx_backups); then
    sx_log "ERROR retention : cannot list the bucket ${OCP_BACKUP_S3_BUCKET}"
    return 1
  fi
  limit=$(( $(date +%s) - days * 86400 ))
  # A complete backup is kept when it is one of the keep_count most recent ones or younger than keep_days days.
  while IFS=$'\t' read -r epoch name state rest; do
    if [ "${state}" != "complete" ]; then continue; fi
    rank=$(( rank + 1 ))
    if [ "${rank}" -le "${count}" ] || { [ "${days}" -gt 0 ] && [ "${epoch}" -ge "${limit}" ]; }; then
      oldest_kept="${epoch}"
    else
      doomed+=("${name}")
    fi
  done <<< "${table}"
  if [ -z "${oldest_kept}" ]; then
    sx_log "retention : no complete backup would be kept, nothing is deleted"
    return 0
  fi
  # An incomplete folder (a run interrupted between its two files) is deleted once it is older than every backup kept.
  while IFS=$'\t' read -r epoch name state rest; do
    if [ "${state}" = "incomplete" ] && [ "${epoch}" -lt "${oldest_kept}" ]; then doomed+=("${name}"); fi
  done <<< "${table}"
  if [ "${#doomed[@]}" -eq 0 ]; then
    sx_log "retention : ${rank} complete backup(s) in the bucket, nothing to delete (keep_days=${days}, keep_count=${count})"
    return 0
  fi
  for name in "${doomed[@]}"; do
    if [[ ! "${name}" =~ ${sx_name_re} ]]; then continue; fi
    sx_log "retention : deleting ${name}"
    if ! mcli rm --recursive --force --quiet "${sx_target}/${name}/"; then failed=1; fi
  done
  # mc does not report every refused deletion as an error (missing permission, object lock) : check the bucket.
  if table=$(sx_backups); then
    while IFS=$'\t' read -r epoch name state rest; do
      if [ -n "${name}" ]; then present["${name}"]=1; fi
    done <<< "${table}"
    for name in "${doomed[@]}"; do
      if [ -n "${present[${name}]:-}" ]; then
        sx_log "ERROR retention : ${name} is still in the bucket"
        failed=1
      fi
    done
  else
    failed=1
  fi
  if [ "${failed}" -ne 0 ]; then
    sx_log "ERROR retention : the old backups could not all be deleted (permission to delete objects, object lock ?)"
    return 1
  fi
  sx_log "retention : ${#doomed[@]} backup folder(s) deleted (keep_days=${days}, keep_count=${count})"
}

# keep_pending : limit the backups waiting on this node, the one of this run included (0 keeps them all).
if [ "${sx_keep_pending}" -gt 0 ]; then
  mapfile -t sx_waiting < <(sx_pending)
  for (( sx_i = 0; sx_i <= ${#sx_waiting[@]} - sx_keep_pending; sx_i++ )); do
    sx_log "keep_pending=${sx_keep_pending} : deleting ${sx_waiting[sx_i]#/host} on node ${sx_node}, which was never uploaded"
    rm -rf -- "${sx_waiting[sx_i]}"
  done
fi

# The script of the image removes this directory once everything is uploaded : it tells below how far a failed run went.
mkdir -p "${sx_pending_dir}"
sx_rc=0
/usr/local/bin/backup.sh || sx_rc=$?
if [ "${sx_rc}" -ne 0 ]; then
  if [ ! -d "${sx_pending_dir}" ]; then
    sx_log "ERROR the backup is in the bucket, but its expiration rule could not be read or set (exit code ${sx_rc})"
    if [ "${sx_mode}" = "lifecycle" ]; then
      sx_log "ERROR an object store without the S3 lifecycle API needs etcdBackup.retention_mode: prune (or none)"
    fi
  else
    mapfile -t sx_waiting < <(sx_pending)
    if [ "${#sx_waiting[@]}" -eq 0 ]; then
      rmdir "${sx_pending_dir}" 2>/dev/null || true
      sx_log "ERROR no snapshot was taken (exit code ${sx_rc}) : see the messages above"
    else
      sx_log "ERROR the upload did not complete (exit code ${sx_rc}) : ${#sx_waiting[@]} backup(s) wait in /var/tmp/etcd-backup on node ${sx_node}, the next run on this node uploads them"
    fi
  fi
  exit "${sx_rc}"
fi

case "${sx_mode}" in
  lifecycle) sx_log "retention : expiration rule of ${OCP_BACKUP_KEEP_DAYS} day(s) on the whole bucket (S3 lifecycle)" ;;
  none) sx_log "retention : none, this job deletes nothing" ;;
  prune)
    if ! sx_prune; then
      sx_log "ERROR the backup of this run is in the bucket, only the retention failed"
      exit 1
    fi
    ;;
esac
sx_log "backup done on node ${sx_node}"
{{- end -}}

{{/* Restore preparation: downloads one backup of the bucket in the directory mounted on /restore and prints
     the command of the restore, which stays a manual step */}}
{{- define "etcd-backup.script.restore" -}}
# --- restore preparation : download one backup of the bucket on this control plane node ---------------
# Nothing is restored here. The directory of the node is mounted on /restore.
sx_backup="${SX_RESTORE_BACKUP:-latest}"
sx_dir="${SX_RESTORE_DIR:-/home/core/assets/etcd-restore}"
sx_node="${SX_NODE_NAME:-unknown}"
sx_min_free=1073741824

if ! mcli alias set "${OCP_BACKUP_S3_NAME}" "${OCP_BACKUP_S3_HOST}" "${OCP_BACKUP_S3_ACCESS_KEY}" "${OCP_BACKUP_S3_SECRET_KEY}" > /dev/null; then
  sx_log "ERROR cannot reach the object store ${OCP_BACKUP_S3_HOST} with the keys of the secret"
  exit 1
fi

if ! sx_table=$(sx_backups); then
  sx_log "ERROR cannot list the bucket ${OCP_BACKUP_S3_BUCKET}"
  exit 1
fi
sx_log "backups of the bucket ${OCP_BACKUP_S3_BUCKET}, most recent first (20 at most) :"
sx_shown=0
while IFS=$'\t' read -r sx_epoch sx_name sx_state sx_snap_size sx_res_size sx_snap sx_res; do
  if [ -z "${sx_name}" ] || [ "${sx_shown}" -ge 20 ]; then continue; fi
  sx_shown=$(( sx_shown + 1 ))
  sx_log "  ${sx_name}  ${sx_state}  snapshot $(( sx_snap_size / 1048576 )) MiB"
done <<< "${sx_table}"
if [ "${sx_shown}" -eq 0 ]; then sx_log "  none"; fi
if [ "${sx_backup}" = "list" ]; then
  sx_log "etcdRestore.backup is 'list' : nothing is downloaded"
  exit 0
fi

# The backup asked for : latest is the most recent complete one.
if [ "${sx_backup}" != "latest" ] && [[ ! "${sx_backup}" =~ ${sx_name_re} ]]; then
  sx_log "ERROR etcdRestore.backup must be latest, list or the name of a backup folder listed above (got '${sx_backup}')"
  exit 1
fi
sx_found=""
while IFS=$'\t' read -r sx_epoch sx_name sx_state sx_snap_size sx_res_size sx_snap sx_res; do
  if [ "${sx_backup}" = "latest" ] && [ "${sx_state}" != "complete" ]; then continue; fi
  if [ "${sx_backup}" = "latest" ] || [ "${sx_backup}" = "${sx_name}" ]; then sx_found="${sx_name}"; break; fi
done <<< "${sx_table}"
if [ -z "${sx_found}" ]; then
  sx_log "ERROR no backup '${sx_backup}' in the bucket ${OCP_BACKUP_S3_BUCKET}"
  exit 1
fi
if [ "${sx_state}" != "complete" ]; then
  sx_log "ERROR ${sx_found} is incomplete : cluster-restore.sh needs one snapshot and one static resources archive of the same backup"
  exit 1
fi

# Each backup goes in its own sub-directory : cluster-restore.sh takes the last snapshot it finds in the directory it is given.
sx_dest="/restore/${sx_found}"
mkdir -p "${sx_dest}"
chmod 700 /restore "${sx_dest}"
sx_files=("${sx_snap}" "${sx_res}")
sx_sizes=("${sx_snap_size}" "${sx_res_size}")
sx_need=0
for sx_i in 0 1; do
  if [ "$(stat -c %s "${sx_dest}/${sx_files[sx_i]}" 2>/dev/null || true)" != "${sx_sizes[sx_i]}" ]; then
    sx_need=$(( sx_need + sx_sizes[sx_i] ))
  fi
done
sx_free=$(df -B1 --output=avail /restore | tail -n 1 | tr -d ' ')
if [ "$(( sx_free - sx_need ))" -lt "${sx_min_free}" ]; then
  sx_log "ERROR not enough space in ${sx_dir} on node ${sx_node} : $(( sx_need / 1048576 )) MiB to download, $(( sx_free / 1048576 )) MiB free, 1024 MiB must stay free"
  exit 1
fi
for sx_i in 0 1; do
  sx_file="${sx_files[sx_i]}"
  sx_size="${sx_sizes[sx_i]}"
  if [ "$(stat -c %s "${sx_dest}/${sx_file}" 2>/dev/null || true)" = "${sx_size}" ]; then
    sx_log "${sx_file} is already in ${sx_dir}/${sx_found} with the size it has in the bucket : not downloaded again"
    continue
  fi
  sx_log "downloading ${sx_file} ($(( sx_size / 1048576 )) MiB)"
  mcli cp --quiet "${sx_target}/${sx_found}/${sx_file}" "${sx_dest}/${sx_file}"
  if [ "$(stat -c %s "${sx_dest}/${sx_file}" 2>/dev/null || true)" != "${sx_size}" ]; then
    sx_log "ERROR ${sx_file} does not have the size it has in the bucket (${sx_size} bytes) after the download"
    exit 1
  fi
done
chmod 600 "${sx_dest}/${sx_snap}" "${sx_dest}/${sx_res}"
# What cluster-restore.sh will see : exactly one snapshot and one archive.
sx_count=0
for sx_file in "${sx_dest}"/snapshot*.db "${sx_dest}"/static_kuberesources*.tar.gz; do
  if [ -f "${sx_file}" ]; then sx_count=$(( sx_count + 1 )); fi
done
if [ "${sx_count}" -ne 2 ]; then
  sx_log "ERROR ${sx_dir}/${sx_found} holds ${sx_count} snapshot and archive files instead of 2 : empty it and run the job again"
  exit 1
fi

sx_log "backup ${sx_found} is ready on node ${sx_node}, in ${sx_dir}/${sx_found} :"
sx_log "  ${sx_snap} ($(( sx_snap_size / 1048576 )) MiB)"
sx_log "  ${sx_res} ($(( sx_res_size / 1048576 )) MiB)"
if [ "$(( sx_free - sx_need ))" -lt "$(( 2 * sx_snap_size ))" ]; then
  sx_log "WARNING less than twice the size of the snapshot stays free on the file system of ${sx_dir}. The restore copies"
  sx_log "WARNING the snapshot and rebuilds the database in /var/lib/etcd : check the free space of the node first"
fi
sx_log "Nothing was restored. Restoring etcd stops the control plane : it is done by hand, with an SSH session opened on"
sx_log "every control plane node beforehand, and only as a last resort. Follow the procedure that restores the cluster to a"
sx_log "previous state, in the etcd documentation of the OpenShift version of this cluster, with node ${sx_node} as the"
sx_log "recovery host and this backup directory :"
sx_log "  sudo -E /usr/local/bin/cluster-restore.sh '${sx_dir}/${sx_found}'"
sx_log "The backup must come from the same OpenShift z-stream release as the cluster. The archive holds the encryption"
sx_log "keys of etcd : once the cluster is restored, delete the directory with"
sx_log "  sudo rm -rf '${sx_dir}'"
{{- end -}}
