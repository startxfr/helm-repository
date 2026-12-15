{{/* vim: set filetype=mustache: */}}

{{/*
Shell scripts of the backup and restore containers, included in the command of the two CronJobs.
They are plain bash without any template action: every setting comes from an environment variable.
They need what the image of the chart ships: bash, coreutils, findutils, jq and the MinIO client (mcli).
The encryption of the backups uses the openssl command of the node.
*/}}

{{/* Shared by the two scripts: log format and list of the backups of the bucket (one line per backup folder) */}}
{{- define "etcd-backup.script.common" -}}
# --- shared by the backup and the restore scripts of this chart ---------------------------------------
sx_target="${OCP_BACKUP_S3_NAME}/${OCP_BACKUP_S3_BUCKET}"
# Name of the folder that each backup creates in the bucket (OCP_BACKUP_DIRNAME).
sx_name_re='^etcd-backup-[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'

sx_log() { printf '[etcd-backup] %s\n' "$*"; }

# sx_backups : one line per backup folder of the bucket, most recent first, tab separated :
#   epoch, folder, complete|encrypted|incomplete, size of the snapshot, size of the static resources, both file names.
# complete : the folder holds exactly one snapshot and one static resources archive, which is what cluster-restore.sh
# needs. encrypted : it holds both encrypted (.enc), with the key of the backup, the checksums and DECRYPT.txt.
# Anything else in the bucket is ignored.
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
    | map(select(.file | test("^snapshot.*\\.db(\\.enc)?$"))) as $snap
    | map(select(.file | test("^static_kuberesources.*\\.tar\\.gz(\\.enc)?$"))) as $res
    | (map(select(.file == "backup.key.enc" or .file == "SHA256SUMS.enc" or .file == "DECRYPT.txt")) | length) as $extra
    | (if ($snap | length) != 1 or ($res | length) != 1 then "incomplete"
       elif ($snap[0].file | endswith(".enc")) and ($res[0].file | endswith(".enc")) then
         (if $extra == 3 then "encrypted" else "incomplete" end)
       elif ($snap[0].file | endswith(".enc")) or ($res[0].file | endswith(".enc")) then "incomplete"
       else "complete" end) as $state
    | [ .[0].folder, $state,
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

{{/* Backup. Without encryption it runs the backup script of the image, which takes the snapshot, uploads it and
     sets the lifecycle rule, and applies keep_pending and retention_mode: prune around it.
     With etcdBackup.encryption it takes the snapshot with cluster-backup.sh as the image does, encrypts the
     files on the node, uploads them, then applies the retention */}}
{{- define "etcd-backup.script.backup" -}}
# --- backup ---------------------------------------------------------------------------------------------
# Without encryption, the script of the image takes the snapshot, uploads it and, in lifecycle mode, sets the rule.
# With encryption (etcdBackup.encryption), the same steps are done below and the files are encrypted on the node
# between the snapshot and the upload : nothing leaves the node in clear.
sx_mode="${SX_RETENTION_MODE:-lifecycle}"
sx_keep_pending="${SX_KEEP_PENDING:-0}"
sx_encrypt="${SX_ENCRYPT:-false}"
sx_node="${SX_NODE_NAME:-unknown}"
sx_pending_dir=/host/var/tmp/etcd-backup
sx_min_free=1073741824
# Encryption is done by the OpenSSL of the node, through chroot like cluster-backup.sh. Each backup has its own random
# key, which only exists in the memory of this script and, encrypted for the public key of the values, in
# backup.key.enc. These options are written in DECRYPT.txt (sx_note) : a change here is a change of format.
sx_enc_dir=/host/var/tmp/etcd-backup-enc
sx_enc_opts=(-aes-256-cbc -pbkdf2 -md sha256 -iter 10000 -saltlen 16)
sx_wrap_opts=(-pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 -pkeyopt rsa_mgf1_md:sha256)
sx_fingerprint=""

case "${sx_mode}" in
  lifecycle|prune|none) ;;
  *) sx_log "ERROR etcdBackup.retention_mode must be lifecycle, prune or none (got '${sx_mode}')"; exit 1 ;;
esac
case "${sx_keep_pending}" in
  ''|*[!0-9]*) sx_log "ERROR etcdBackup.keep_pending must be a number (got '${sx_keep_pending}')"; exit 1 ;;
esac
case "${sx_encrypt}" in
  true|false) ;;
  *) sx_log "ERROR SX_ENCRYPT must be true or false (got '${sx_encrypt}')"; exit 1 ;;
esac
if [ "${sx_encrypt}" = "true" ] && [ "${sx_mode}" = "lifecycle" ]; then
  sx_log "ERROR etcdBackup.encryption needs etcdBackup.retention_mode prune or none"
  exit 1
fi

# Folders of the node that hold a snapshot, encrypted or not : backups that a previous run took but could not upload.
sx_pending() {
  local dir file
  for dir in "${sx_pending_dir}"/etcd-backup-*/; do
    for file in "${dir}"snapshot*.db "${dir}"snapshot*.db.enc; do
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
  # A complete backup, encrypted or not, is kept when it is one of the keep_count most recent ones or younger than
  # keep_days days.
  while IFS=$'\t' read -r epoch name state rest; do
    if [ "${state}" = "incomplete" ]; then continue; fi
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
  # An incomplete folder (a run interrupted between two files) is deleted once it is older than every backup kept.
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

sx_ossl() { chroot /host /usr/bin/openssl "$@"; }

# The key of a backup is given to OpenSSL in its environment : a command line is visible to the other processes of the
# node and to whatever records the commands that run on it.
sx_ossl_key() {
  local key="$1"
  shift
  SX_BACKUP_KEY="${key}" chroot /host /usr/bin/openssl "$@" -pass env:SX_BACKUP_KEY
}

# sx_enc_setup : before any snapshot, check that this node can encrypt for the public key of the values.
sx_enc_setup() {
  local pub="${sx_enc_dir}/public.pem" version text key probe bits=""
  if [ -z "${SX_ENCRYPT_PUBLIC_KEY:-}" ]; then
    sx_log "ERROR etcdBackup.encryption is enabled without etcdBackup.encryption.publicKey"
    return 1
  fi
  rm -rf -- "${sx_enc_dir}"
  if ! mkdir -m 700 "${sx_enc_dir}" || ! printf '%s\n' "${SX_ENCRYPT_PUBLIC_KEY}" > "${pub}"; then
    sx_log "ERROR cannot write in /var/tmp on node ${sx_node}"
    return 1
  fi
  trap 'rm -rf -- "${sx_enc_dir}"' EXIT
  read -r _ version _ < <(sx_ossl version) || version=""
  if [ -z "${version}" ]; then
    sx_log "ERROR the openssl command of node ${sx_node} does not run (chroot /host /usr/bin/openssl) : see its message above"
    return 1
  fi
  if ! sx_fingerprint=$(sx_ossl pkey -pubin -in "${pub#/host}" -outform DER | sha256sum | cut -d ' ' -f 1); then
    sx_log "ERROR etcdBackup.encryption.publicKey is not a public key that OpenSSL ${version} of node ${sx_node} reads (PEM, BEGIN PUBLIC KEY)"
    return 1
  fi
  text=$(sx_ossl pkey -pubin -in "${pub#/host}" -noout -text 2> /dev/null) || text=""
  if [[ "${text}" =~ \(([0-9]+)\ bit ]]; then bits="${BASH_REMATCH[1]}"; fi
  if [ -n "${bits}" ] && [ "${bits}" -lt 2048 ]; then
    sx_log "ERROR etcdBackup.encryption.publicKey must be an RSA public key of 2048 bits or more (got ${bits} bits)"
    return 1
  fi
  # One key encrypted for the public key, and one encryption and decryption with the options used for the files.
  key=$(sx_ossl rand -hex 32) || key=""
  if [ "${#key}" -ne 64 ]; then
    sx_log "ERROR OpenSSL ${version} of node ${sx_node} could not draw a random key"
    return 1
  fi
  if ! printf '%s' "${key}" | sx_ossl pkeyutl -encrypt -pubin -inkey "${pub#/host}" "${sx_wrap_opts[@]}" -out "${sx_enc_dir#/host}/check.enc"; then
    sx_log "ERROR OpenSSL ${version} of node ${sx_node} cannot encrypt for etcdBackup.encryption.publicKey, which must be an RSA public key : see its message above"
    return 1
  fi
  probe=$(printf 'etcd-backup' | sx_ossl_key "${key}" enc -e "${sx_enc_opts[@]}" | sx_ossl_key "${key}" enc -d "${sx_enc_opts[@]}") || probe=""
  if [ "${probe}" != "etcd-backup" ]; then
    sx_log "ERROR OpenSSL ${version} of node ${sx_node} cannot encrypt the way this chart does (openssl enc ${sx_enc_opts[*]}) : see its message above. The option -saltlen needs OpenSSL 3.2 or later"
    return 1
  fi
  sx_log "encryption : OpenSSL ${version} of node ${sx_node}, RSA public key of ${bits:-unknown} bits, SHA-256 fingerprint ${sx_fingerprint}"
}

# sx_space : the snapshot and its encrypted copy are on the node at the same time.
sx_space() {
  local size free
  size=$(stat -c %s /host/var/lib/etcd/member/snap/db 2> /dev/null) || size=""
  free=$(df -B1 --output=avail "${sx_pending_dir}" 2> /dev/null | tail -n 1 | tr -d ' ') || free=""
  if [[ ! "${size}" =~ ^[0-9]+$ ]] || [[ ! "${free}" =~ ^[0-9]+$ ]]; then
    sx_log "free space not checked on node ${sx_node} : the size of the etcd database or the free space of /var/tmp is unknown"
    return 0
  fi
  if [ "${free}" -lt "$(( 2 * size + sx_min_free ))" ]; then
    sx_log "ERROR not enough space in /var/tmp on node ${sx_node} to take a snapshot and encrypt it : the etcd database is $(( size / 1048576 )) MiB, $(( free / 1048576 )) MiB are free, twice the database and 1024 MiB are needed"
    return 1
  fi
}

# sx_note <clear file names> : DECRYPT.txt, the way to decrypt one backup, kept next to its files.
sx_note() {
  local name
  printf '%s\n' \
    "This etcd backup is encrypted (Helm chart cluster-etcdbackup, etcdBackup.encryption)." \
    "" \
    "backup.key.enc is the key of this backup, encrypted with the RSA public key of the chart values (RSA-OAEP with" \
    "SHA-256). SHA-256 fingerprint of that public key, in DER form :" \
    "${sx_fingerprint}" \
    "The other .enc files are encrypted with the key of this backup : AES-256-CBC, key and IV derived by PBKDF2 with" \
    "SHA-256, 10000 iterations and a salt of 16 bytes." \
    "" \
    "1. Where the private key is kept, which is never the cluster, decrypt the key of this backup. The fingerprint of a" \
    "   private key is given by : openssl pkey -in PRIVATE_KEY.pem -pubout -outform DER | sha256sum" \
    "" \
    "openssl pkeyutl -decrypt -inkey PRIVATE_KEY.pem ${sx_wrap_opts[*]} -in backup.key.enc -out backup.key" \
    "" \
    "2. In the directory of the encrypted files, with OpenSSL 3.2 or later, decrypt them. Each command asks for a" \
    "   password : paste the content of backup.key (or add -pass file:backup.key when that file is in the directory)." \
    ""
  for name in "$@" SHA256SUMS; do
    printf '%s\n' "openssl enc -d ${sx_enc_opts[*]} -in ${name}.enc -out ${name}"
  done
  printf '%s\n' \
    "" \
    "3. Check the decrypted files, then delete backup.key wherever it was written." \
    "" \
    "sha256sum -c SHA256SUMS"
}

# sx_seal_write <dir> <clear files> : write the encrypted files of one folder under a temporary name, then give them
# their name. DECRYPT.txt is named last : it tells that the encrypted files of the folder are complete.
sx_seal_write() {
  local dir="$1" node_dir="${1#/host}" key file name
  local -a names=()
  shift
  for file in "$@"; do
    name="${file##*/}"
    case "${name}" in
      backup.key|SHA256SUMS) sx_log "ERROR ${node_dir} holds ${name}, a name that the encryption uses"; return 1 ;;
    esac
    names+=("${name}")
  done
  key=$(sx_ossl rand -hex 32) || return 1
  if [ "${#key}" -ne 64 ]; then return 1; fi
  printf '%s' "${key}" | sx_ossl pkeyutl -encrypt -pubin -inkey "${sx_enc_dir#/host}/public.pem" "${sx_wrap_opts[@]}" -out "${node_dir}/backup.key.enc.tmp" || return 1
  # checksums of the clear files, to check them once they are decrypted
  ( cd "${dir}" && sha256sum -- "${names[@]}" ) | sx_ossl_key "${key}" enc -e "${sx_enc_opts[@]}" -out "${node_dir}/SHA256SUMS.enc.tmp" || return 1
  for name in "${names[@]}"; do
    sx_ossl_key "${key}" enc -e "${sx_enc_opts[@]}" -in "${node_dir}/${name}" -out "${node_dir}/${name}.enc.tmp" || return 1
  done
  key=""
  sx_note "${names[@]}" > "${dir}/DECRYPT.txt.tmp" || return 1
  sync -- "${dir}"/*.tmp || return 1
  for name in backup.key SHA256SUMS "${names[@]}"; do
    mv -f -- "${dir}/${name}.enc.tmp" "${dir}/${name}.enc" || return 1
  done
  mv -f -- "${dir}/DECRYPT.txt.tmp" "${dir}/DECRYPT.txt" || return 1
  sync -- "${dir}" || return 1
}

# sx_seal <dir> : encrypt what is still clear in one backup folder of the node. The clear files are removed once every
# encrypted file is written and synced : a run that was interrupted starts again from them.
sx_seal() {
  local dir="$1" node_dir="${1#/host}" file
  local -a clear=()
  if [ -n "$(find "${dir}" -mindepth 1 ! -type f -print -quit)" ]; then
    sx_log "ERROR ${node_dir} on node ${sx_node} does not only hold files : it cannot be encrypted"
    return 1
  fi
  mapfile -d '' -t clear < <(find "${dir}" -mindepth 1 -maxdepth 1 -type f ! -name '*.enc' ! -name '*.tmp' ! -name DECRYPT.txt -print0 | LC_ALL=C sort -z)
  if [ "${#clear[@]}" -eq 0 ]; then return 0; fi
  if [ -f "${dir}/DECRYPT.txt" ]; then
    # The encrypted files are complete : a run stopped while it removed the clear files.
    for file in "${clear[@]}"; do
      if [ ! -f "${file}.enc" ]; then
        sx_log "ERROR ${node_dir} on node ${sx_node} holds ${file##*/}, which is not part of its encrypted backup : check that folder by hand"
        return 1
      fi
    done
    rm -f -- "${clear[@]}"
    return 0
  fi
  # What an interrupted run left is encrypted again from the clear files. An encrypted file whose clear file is gone,
  # without DECRYPT.txt, is not something a run leaves : nothing is deleted.
  for file in "${dir}"/*.enc; do
    case "${file##*/}" in backup.key.enc|SHA256SUMS.enc|'*.enc') continue ;; esac
    if [ ! -f "${file%.enc}" ]; then
      sx_log "ERROR ${node_dir} on node ${sx_node} holds ${file##*/} without its clear file, next to clear files : check that folder by hand"
      return 1
    fi
  done
  rm -f -- "${dir}"/*.enc "${dir}"/*.tmp
  sx_log "encrypting ${node_dir} on node ${sx_node}"
  if ! sx_seal_write "${dir}" "${clear[@]}"; then
    rm -f -- "${dir}"/*.enc "${dir}"/*.tmp "${dir}/DECRYPT.txt"
    sx_log "ERROR ${node_dir} could not be encrypted on node ${sx_node} (see the messages above) : it stays on the node, in clear, and is not uploaded"
    return 1
  fi
  rm -f -- "${clear[@]}"
}

# sx_sealed <dir> : true when the folder only holds encrypted files and DECRYPT.txt, which is all that may leave the node.
sx_sealed() {
  local dir="$1" file
  if [ -n "$(find "${dir}" -mindepth 1 ! \( -type f \( -name '*.enc' -o -name DECRYPT.txt \) \) -print -quit)" ]; then
    return 1
  fi
  for file in "${dir}"/*.enc; do
    if [ ! -f "${file}" ] || [ "${file##*/}" = "backup.key.enc" ]; then continue; fi
    if [ "$(head -c 8 "${file}" | tr -d '\000')" != "Salted__" ]; then return 1; fi
  done
  return 0
}

# sx_upload <folders> : move backup folders of the node to the bucket, each one only when it is entirely encrypted.
# Returns 1 when a folder was left on the node because it is not, 2 when the object store refused an upload.
sx_upload() {
  local dir name rc=0
  for dir in "$@"; do
    dir="${dir%/}"
    name="${dir##*/}"
    if [ ! -d "${dir}" ]; then continue; fi
    if ! sx_sealed "${dir}"; then
      sx_log "ERROR ${dir#/host} on node ${sx_node} is not entirely encrypted : it stays on the node and is not uploaded"
      rc=1
      continue
    fi
    if [ -z "$(find "${dir}" -type f -print -quit)" ]; then
      rmdir -- "${dir}" || rc=1
      continue
    fi
    if ! mcli mv --recursive --quiet "${dir}" "${sx_target}" || { [ -d "${dir}" ] && [ -n "$(find "${dir}" -type f -print -quit)" ]; }; then
      sx_log "ERROR the upload of ${name} did not complete : it waits, encrypted, in /var/tmp/etcd-backup on node ${sx_node}, the next run on this node uploads it"
      return 2
    fi
    rm -rf -- "${dir}"
    sx_log "${name} is in the bucket, encrypted"
  done
  return "${rc}"
}

# sx_run_encrypted : the backup of this run, and those that earlier runs left on this node, encrypted then uploaded.
sx_run_encrypted() {
  local dir folder rc=0 sent=0
  if ! sx_enc_setup; then return 1; fi
  # As with the script of the image, no snapshot is taken when the object store does not answer.
  if ! mcli alias set "${OCP_BACKUP_S3_NAME}" "${OCP_BACKUP_S3_HOST}" "${OCP_BACKUP_S3_ACCESS_KEY}" "${OCP_BACKUP_S3_SECRET_KEY}" > /dev/null; then
    sx_log "ERROR cannot reach the object store ${OCP_BACKUP_S3_HOST} with the keys of the secret : no snapshot was taken"
    return 1
  fi
  if ! mkdir -p "${sx_pending_dir}"; then
    sx_log "ERROR cannot write in /var/tmp on node ${sx_node}"
    return 1
  fi
  # What earlier runs left on this node goes first : it frees the space that the snapshot needs.
  for dir in "${sx_pending_dir}"/etcd-backup-*/; do
    if [ -d "${dir}" ] && ! sx_seal "${dir%/}"; then rc=1; fi
  done
  sx_upload "${sx_pending_dir}"/etcd-backup-*/ || sent=$?
  if [ "${sent}" -ne 0 ]; then rc=1; fi
  folder=$(date "${OCP_BACKUP_DIRNAME}") || folder=""
  if [[ ! "${folder}" =~ ${sx_name_re} ]]; then
    sx_log "ERROR OCP_BACKUP_DIRNAME does not give the name of a backup folder (got '${folder}')"
    rc=1
  elif ! sx_space; then
    rc=1
  elif ! mkdir -p "${sx_pending_dir}/${folder}" || ! chroot /host /usr/local/bin/cluster-backup.sh "/var/tmp/etcd-backup/${folder}"; then
    sx_log "ERROR no snapshot was taken : see the messages above"
    rc=1
    # cluster-backup.sh removes its two files when it fails : what may be left of this run is of no use.
    rm -rf -- "${sx_pending_dir:?}/${folder:?}"
  elif ! sx_seal "${sx_pending_dir}/${folder}"; then
    rc=1
  elif [ "${sent}" -eq 2 ]; then
    sx_log "ERROR ${folder} waits, encrypted, in /var/tmp/etcd-backup on node ${sx_node} : the upload before it did not complete"
  elif ! sx_upload "${sx_pending_dir}/${folder}"; then
    rc=1
  fi
  rmdir "${sx_pending_dir}" 2> /dev/null || true
  return "${rc}"
}

# keep_pending : limit the backups waiting on this node, the one of this run included (0 keeps them all).
if [ "${sx_keep_pending}" -gt 0 ]; then
  mapfile -t sx_waiting < <(sx_pending)
  for (( sx_i = 0; sx_i <= ${#sx_waiting[@]} - sx_keep_pending; sx_i++ )); do
    sx_log "keep_pending=${sx_keep_pending} : deleting ${sx_waiting[sx_i]#/host} on node ${sx_node}, which was never uploaded"
    rm -rf -- "${sx_waiting[sx_i]}"
  done
fi

if [ "${sx_encrypt}" = "true" ]; then
  if ! sx_run_encrypted; then
    sx_log "ERROR the run ended with errors on node ${sx_node} : see the messages above"
    exit 1
  fi
else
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
     the command of the restore, which stays a manual step, like the decryption of an encrypted backup */}}
{{- define "etcd-backup.script.restore" -}}
# --- restore preparation : download one backup of the bucket on this control plane node ---------------
# Nothing is restored here, and an encrypted backup is not decrypted here : its private key never comes on the
# cluster. The directory of the node is mounted on /restore.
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

# The backup asked for : latest is the most recent complete one, encrypted or not.
if [ "${sx_backup}" != "latest" ] && [[ ! "${sx_backup}" =~ ${sx_name_re} ]]; then
  sx_log "ERROR etcdRestore.backup must be latest, list or the name of a backup folder listed above (got '${sx_backup}')"
  exit 1
fi
sx_found=""
while IFS=$'\t' read -r sx_epoch sx_name sx_state sx_snap_size sx_res_size sx_snap sx_res; do
  if [ "${sx_backup}" = "latest" ] && [ "${sx_state}" = "incomplete" ]; then continue; fi
  if [ "${sx_backup}" = "latest" ] || [ "${sx_backup}" = "${sx_name}" ]; then sx_found="${sx_name}"; break; fi
done <<< "${sx_table}"
if [ -z "${sx_found}" ]; then
  sx_log "ERROR no backup '${sx_backup}' in the bucket ${OCP_BACKUP_S3_BUCKET}"
  exit 1
fi
if [ "${sx_state}" = "incomplete" ]; then
  sx_log "ERROR ${sx_found} is incomplete : cluster-restore.sh needs one snapshot and one static resources archive of the same backup, and an encrypted backup also needs backup.key.enc, SHA256SUMS.enc and DECRYPT.txt"
  exit 1
fi

# Each backup goes in its own sub-directory : cluster-restore.sh takes the last snapshot it finds in the directory it is given.
sx_dest="/restore/${sx_found}"
mkdir -p "${sx_dest}"
chmod 700 /restore "${sx_dest}"
sx_files=("${sx_snap}" "${sx_res}")
sx_sizes=("${sx_snap_size}" "${sx_res_size}")
sx_extra=()
# Names of the two files once decrypted, which are their names when the backup is not encrypted.
sx_snap_clear="${sx_snap%.enc}"
sx_res_clear="${sx_res%.enc}"
sx_need=0
for sx_i in 0 1; do
  if [ "$(stat -c %s "${sx_dest}/${sx_files[sx_i]}" 2>/dev/null || true)" != "${sx_sizes[sx_i]}" ]; then
    sx_need=$(( sx_need + sx_sizes[sx_i] ))
  fi
done
sx_what="to download"
if [ "${sx_state}" = "encrypted" ]; then
  sx_extra=(backup.key.enc SHA256SUMS.enc DECRYPT.txt)
  # The snapshot is decrypted next to its encrypted file.
  if [ ! -s "${sx_dest}/${sx_snap_clear}" ]; then
    sx_need=$(( sx_need + sx_snap_size ))
    sx_what="to download and to decrypt the snapshot"
  fi
fi
sx_free=$(df -B1 --output=avail /restore | tail -n 1 | tr -d ' ')
if [ "$(( sx_free - sx_need ))" -lt "${sx_min_free}" ]; then
  sx_log "ERROR not enough space in ${sx_dir} on node ${sx_node} : $(( sx_need / 1048576 )) MiB ${sx_what}, $(( sx_free / 1048576 )) MiB free, 1024 MiB must stay free"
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
for sx_file in "${sx_extra[@]}"; do
  mcli cp --quiet "${sx_target}/${sx_found}/${sx_file}" "${sx_dest}/${sx_file}"
  if [ ! -s "${sx_dest}/${sx_file}" ]; then
    sx_log "ERROR ${sx_file} is empty after the download"
    exit 1
  fi
  chmod 600 "${sx_dest}/${sx_file}"
done
chmod 600 "${sx_dest}/${sx_snap}" "${sx_dest}/${sx_res}"
# What cluster-restore.sh will see : it takes the last snapshot and the last archive of the directory it is given.
for sx_file in "${sx_dest}"/snapshot*.db "${sx_dest}"/static_kuberesources*.tar.gz; do
  if [ -f "${sx_file}" ] && [ "${sx_file##*/}" != "${sx_snap_clear}" ] && [ "${sx_file##*/}" != "${sx_res_clear}" ]; then
    sx_log "ERROR ${sx_dir}/${sx_found} holds ${sx_file##*/}, which is not a file of this backup : empty that directory and run the job again"
    exit 1
  fi
done

sx_log "backup ${sx_found} is ready on node ${sx_node}, in ${sx_dir}/${sx_found} :"
sx_log "  ${sx_snap} ($(( sx_snap_size / 1048576 )) MiB)"
sx_log "  ${sx_res} ($(( sx_res_size / 1048576 )) MiB)"
if [ "${sx_state}" = "encrypted" ]; then
  sx_log "This backup is encrypted and nothing was decrypted : the private key never comes on the cluster. Decrypt it before"
  sx_log "the restore, as its file DECRYPT.txt tells, copied here :"
  while IFS= read -r sx_line || [ -n "${sx_line}" ]; do
    sx_log "  |${sx_line:+ ${sx_line}}"
  done < "${sx_dest}/DECRYPT.txt"
  sx_log "backup.key.enc, for step 1, is in the bucket and in that directory. Steps 2 and 3 are done on node ${sx_node}, as"
  sx_log "root, in ${sx_dir}/${sx_found} : cluster-restore.sh only takes the decrypted files."
fi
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
