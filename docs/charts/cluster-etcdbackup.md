# ![cluster-etcdbackup](https://helm-repository.readthedocs.io/en/latest/img/cluster-etcdbackup.svg "Cluster Chart : Etcd backup") Cluster Chart : Etcd backup

[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--etcdbackup-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+etcdbackup+startx)

This helm chart is used to deploy a periodic **OpenShift etcd backup CronJob** writing snapshots to an S3-compatible object store.
It uses the [adfinis/openshift-etcd-backup](https://github.com/adfinis/openshift-etcd-backup) container image and ships
Prometheus alerts for missing or failed backups. It can also render a job template that brings one backup of the bucket
back on a control plane node, ready for the restore procedure of OpenShift, and it can encrypt the backups on the node
before they are uploaded, for a public key whose private key stays out of the cluster.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

- An S3-compatible bucket and an access key / secret key pair with write access
- The bucket must be dedicated to the etcd backups of **one** cluster : every run writes a folder `etcd-backup-<date>` at
  its root, and nothing in that name tells two clusters apart
- The keys must be allowed to list the bucket and to write objects, plus to read and set the lifecycle configuration of
  the bucket in the default retention mode, or to delete objects with `retention_mode: prune` (see [Retention](#retention))
- With `etcdBackup.encryption` : an RSA key pair whose private key is kept out of the cluster, and OpenSSL 3.2 or later
  on the control plane nodes, which RHCOS ships since OpenShift 4.19 (see [Encryption of the backups](#encryption-of-the-backups))
- The backup pods run on a control-plane node with the `privileged` SCC (granted by the chart)
- The image is the third-party [adfinis/openshift-etcd-backup](https://github.com/adfinis/openshift-etcd-backup) image
  (AGPL-3.0, built on `ubi9-minimal`). It runs `privileged`, with `hostPID`, `hostNetwork` and the host root mounted on
  `/host`, because its script runs `chroot /host cluster-backup.sh` : the `hostPath` cannot be narrowed below `/`, and the
  image has full access to the node and to etcd. The chart pins it by digest (`etcdBackup.image.tag` and
  `etcdBackup.image.digest`, `v1.9.7` today) instead of `latest`, so a new image reaches the cluster only when you move the
  digest after reviewing the release ; mirror the image in your own registry with `etcdBackup.image.repository` if you
  need to control the supply chain.

## What the chart renders

| Resource                                     | Sync wave | Purpose                                         |
| -------------------------------------------- | --------- | ----------------------------------------------- |
| `Namespace` (via `project` sub-chart)        | `-10`     | Namespace `etcd-backup`                         |
| `ServiceAccount/etcd-backup`                 | `1`       | Identity for the backup pods                    |
| `Role/use-privileged-scc`                    | `1`       | Allow `use` on the `privileged` SCC             |
| `RoleBinding/etcd-backup-sa-privileged`      | `1`       | Bind SA to Role                                 |
| `ConfigMap/backup-config`                    | `1`       | Non-sensitive S3 settings                       |
| `Secret/etcd-backup-s3`                      | `1`       | Sensitive S3 access/secret keys                 |
| `ConfigMap/s3-ca` (optional)                 | `1`       | Custom CA bundle when `useS3Ca: true`           |
| `CronJob/etcd-backup`                        | `15`      | The backup job itself                           |
| `CronJob/etcd-restore` (optional)            | `15`      | Suspended job template of the restore preparation, with `etcdRestore.enabled: true` |
| `PrometheusRule/etcd-backup-cronjob-monitor` | `30`      | "No recent backup" + "Last job failed" alerts   |

The service account, its role, the ConfigMaps and the secret are rendered when `etcdBackup.enabled` or
`etcdRestore.enabled` is `true` ; the CronJob `etcd-backup` and the PrometheusRule only with `etcdBackup.enabled`.

S3 credentials can either be rendered by the chart (fill `etcdBackup.s3_secret.s3_access_key` and `s3_secret_key`)
or referenced from an existing secret (set `etcdBackup.s3_secret.secretName`, with keys `OCP_BACKUP_S3_ACCESS_KEY` and `OCP_BACKUP_S3_SECRET_KEY`).
The existing secret is the way to keep the keys out of the values, of the Helm release and of the ArgoCD manifests : prefer it.

## Deploy this helm chart on openshift

### 1. Connect to your Openshift cluster

```bash
oc login -t <token> <cluster-url>
```

### 2. Install the repository

```bash
helm repo add startx https://helm-repository.readthedocs.io/en/latest/repos/stable/
```

### 3. Get information about this chart

```bash
helm show chart startx/cluster-etcdbackup
```

### 4. Install this chart

#### Default values

Complete deployment of a project with the following characteristics :

- 1 **namespace:** named **etcd-backup** without constraints
- 1 **serviceAccount:** named **etcd-backup** allowed to use the **privileged** SCC
- 1 **configMap** and 1 **secret** holding the S3 endpoint, bucket and credentials
- 1 **cronJob:** named **etcd-backup** running every 12 hours (`0 */12 * * *`), with an expiration rule of **30 days** set on the bucket (`retention_mode: lifecycle`)
- 1 **prometheusRule** raising an alert when no successful backup happened for **24 hours** or when a job failed since the last successful backup

```bash
# Create the project
helm install cluster-etcdbackup-project startx/cluster-etcdbackup --set project.enabled=true,etcdBackup.enabled=false
# Deploy the etcd backup CronJob
helm install cluster-etcdbackup-instance startx/cluster-etcdbackup --set project.enabled=false,etcdBackup.enabled=true,etcdBackup.s3_endpoint=https://s3.example.com,etcdBackup.s3_bucket_name=my-bucket,etcdBackup.s3_secret.s3_access_key=XXX,etcdBackup.s3_secret.s3_secret_key=YYY
```

#### Other values files

- **startx** : etcd backup every 12 hours with alerting (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-etcdbackup/values-startx.yaml))

```bash
helm install cluster-etcdbackup startx/cluster-etcdbackup -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-etcdbackup/values-startx.yaml
```

## Values files

Example values files shipped with the chart, to use with `helm install -f <file>` :

- **startx** : context `startx/default/infra`; against `values.yaml`: differ on 11 keys, by top-level key: `project` (6), `etcdBackup` (3), `context` (2) (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-etcdbackup/values-startx.yaml))
- `examples/argocd/` : 4 example manifest(s) (see the ArgoCD or usage sections)

```bash
helm install cluster-etcdbackup startx/cluster-etcdbackup -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-etcdbackup/values-startx.yaml
```

## Values dictionary

### Chart level

| Key | Default | Description |
| --- | --- | --- |
| `context.*` | `etcd-backup` app | STARTX deployment context (labels of every object) |
| `project.*` | `enabled: false` | Values of the [project](https://helm-repository.readthedocs.io/en/latest/charts/project) chart, which creates the namespace |

### Backup (`etcdBackup`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Render the CronJob `etcd-backup`, its alerts and the shared resources |
| `namespace` | `etcd-backup` | Namespace of every resource of the chart |
| `schedule` | `0 */12 * * *` | Schedule of the backup |
| `image.repository`, `image.tag`, `image.digest`, `image.pullPolicy` | Adfinis image `v1.9.7` pinned by digest, `IfNotPresent` | Image of the backup and restore pods |
| `resources` | requests `500m` / `128Mi`, limits `1000m` / `512Mi` | Resources of the backup and restore containers |
| `successfulJobsHistoryLimit`, `failedJobsHistoryLimit`, `startingDeadlineSeconds` | `7`, `3`, `600` | History and starting deadline of the CronJob `etcd-backup` |
| `s3_endpoint`, `s3_bucket_name` | empty | URL of the object store and name of the bucket |
| `s3_region` | empty | Local name (alias) of the object store in the backup script; it is not sent as a region. The characters an alias does not accept are replaced, and an empty value becomes `backup` |
| `s3_secret.secretName` | empty | Existing secret holding the keys `OCP_BACKUP_S3_ACCESS_KEY` and `OCP_BACKUP_S3_SECRET_KEY` |
| `s3_secret.s3_access_key`, `s3_secret.s3_secret_key` | empty | Keys rendered in the secret `etcd-backup-s3` when no existing secret is named |
| `retention_mode` | `lifecycle` | Who deletes the old backups : `lifecycle`, `prune` or `none` (see [Retention](#retention)) |
| `keep_days`, `keep_count` | `30`, `10` | Numbers used by the retention (see [Retention](#retention)) |
| `keep_pending` | `0` | Maximum number of backups waiting for their upload on a control plane node ; `0` : no limit (see [Retention](#retention)) |
| `encryption.enabled` | `false` | Encrypt every backup on the control plane node before the upload ; needs `retention_mode: prune` or `none` (see [Encryption of the backups](#encryption-of-the-backups)) |
| `encryption.publicKey` | empty | RSA public key in PEM format (`-----BEGIN PUBLIC KEY-----`, 2048 bits or more) that the backups are encrypted for ; its private key never goes in the cluster |
| `dnsPolicy` | `ClusterFirst` | DNS policy of the pods, which use the host network : `ClusterFirst` resolves with the DNS of the node, `ClusterFirstWithHostNet` also resolves the Services of the cluster (S3 endpoint hosted in the cluster) |
| `extraEnv` | `[]` | Extra environment variables of the backup and restore containers, for example `HTTP_PROXY`, `HTTPS_PROXY` and `NO_PROXY` on a cluster with a cluster-wide proxy |
| `useS3Ca`, `s3CaCert` | `false`, empty | PEM bundle of the private CA of the S3 endpoint |
| `alerting.enabled`, `alerting.noBackupForHours`, `alerting.severity` | `true`, `24`, `critical` | Alerts of the backup (see [Alerts](#alerts)) |

### Restore preparation (`etcdRestore`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Render the suspended CronJob `etcd-restore` and the shared resources |
| `backup` | `latest` | Backup to download : `latest` (the most recent complete backup), the name of a backup folder of the bucket, or `list` to only print the backups of the bucket |
| `node` | empty | Control plane node that receives the backup (value of its `kubernetes.io/hostname` label) ; empty : any control plane node, named in the log of the job |
| `directory` | `/home/core/assets/etcd-restore` | Directory of the node that receives the backup, in one sub-directory per backup ; below `/home/core` only (the restore pod is privileged and runs `chmod 700` on it) : any other path, `/etc` or `..` included, is refused |

The restore preparation uses the S3 settings, the image, the resources, `dnsPolicy`, `extraEnv` and the CA of `etcdBackup`.

## Retention

Every run uploads one folder `etcd-backup-<date>` holding the snapshot and the static resources of the control plane.
`etcdBackup.retention_mode` tells who deletes the old ones :

| `retention_mode` | Who deletes | What it needs | What it touches |
| --- | --- | --- | --- |
| `lifecycle` (default) | The object store, with an expiration rule of `keep_days` days that the backup script of the image sets on the bucket after each upload | An object store with the S3 lifecycle API ; `keep_count` is not used | Every object of the bucket : the rule has no prefix, and an expiration rule already set on the bucket is changed to `keep_days` days |
| `prune` | The job itself, after each successful upload | The permission to list the bucket and to delete objects | Only the folders named `etcd-backup-<date>` |
| `none` | Nobody | Nothing | Nothing |

With `lifecycle`, an object store that does not implement the lifecycle API (Dell PowerScale OneFS at the time of
writing) makes every run fail **after** the upload : the backups are in the bucket, nothing expires, and both alerts
fire. The log of the job then ends on a failed `mcli ilm rule add` command : use `prune` on such a store.

With `prune`, a backup is deleted when it is older than `keep_days` days **and** is not one of the `keep_count` most
recent complete backups. `keep_days: 0` keeps only the `keep_count` most recent backups, `keep_count: 0` only applies
the age, and nothing is deleted when both are `0`. Old backups are only deleted after the backup of the run is
uploaded, so a job that fails for weeks never empties the bucket, which an expiration rule does. A folder that holds only
one of the two files of a backup (a run interrupted between them) is never counted, and is deleted once every backup
kept is more recent. A deletion that the object store refuses (missing permission, object lock) fails the job, and the
log says that the backup of the run is in the bucket.

Switching from `lifecycle` to `prune` or `none` does not remove the expiration rule that previous runs set on the
bucket : remove it on the object store when it must not apply any more.

A backup that could not be uploaded (object store unreachable) stays in `/var/tmp/etcd-backup` on the control plane
node that took it, and the next run on that node uploads it with its own. `keep_pending` limits how many of them a
node keeps, the backup of the run included : beyond it the oldest ones are deleted before a new snapshot is taken.
The default `0` keeps them all, as the image does : on a long outage, watch the disk of the control plane nodes.

With the default values (`lifecycle`, `keep_pending: 0` and no encryption) the CronJob runs the backup script of the
image exactly as it always did. `prune`, `none` and a `keep_pending` above `0` wrap that script in a bash script of the
chart, which only uses what the image ships (`bash`, `jq` and the MinIO client). With `encryption`, the script of the
chart does the steps of the image itself, to encrypt between the snapshot and the upload (see
[Encryption of the backups](#encryption-of-the-backups)).

## Alerts

With `etcdBackup.alerting.enabled`, the chart renders two alerts with the severity `alerting.severity` :

- `EtcdBackupNoRecentSuccess` : no backup job succeeded for `alerting.noBackupForHours` hours
- `EtcdBackupLastJobFailed` : a backup job failed and no backup succeeded since. It resolves by itself when a later
  run succeeds, even though the failed job stays in the namespace (`failedJobsHistoryLimit`)

The namespace rendered by the `project` values carries the label `openshift.io/cluster-monitoring: "true"` : the
platform monitoring stack evaluates the rules. In a namespace created another way, set this label or enable the
[monitoring of user-defined projects](https://docs.redhat.com/en/documentation/monitoring_stack_for_red_hat_openshift/4.22/html/configuring_user_workload_monitoring/preparing-to-configure-the-monitoring-stack-uwm) :
without one of the two the PrometheusRule is created but no alert ever fires.

## Content and protection of the backups

A backup is a folder `etcd-backup-<date>` with two files, both required by the restore :

- `snapshot_<date>.db` : the etcd snapshot
- `static_kuberesources_<date>.tar.gz` : the resources of the static pods of the control plane. When the encryption of
  etcd is enabled, this archive holds the encryption keys

By default the chart does not encrypt these files, and the image stores them side by side : whoever reads the bucket
reads every secret of the cluster, whether etcd is encrypted or not. `etcdBackup.encryption` closes that door (see
[Encryption of the backups](#encryption-of-the-backups)). Without it, restrict the bucket to the keys of this chart and
enable the encryption at rest of the object store. In both cases, never share the bucket with another cluster or another
kind of data.

## Encryption of the backups

With `etcdBackup.encryption.enabled: true`, every backup is encrypted on the control plane node, before the upload, for
an RSA public key given in the values. Its private key is not in the cluster : only a restore needs it, and never on a
node. Whoever reads the bucket, even with the S3 keys and the values of the chart, then reads no secret of the cluster.

```yaml
etcdBackup:
  retention_mode: prune
  encryption:
    enabled: true
    publicKey: |
      -----BEGIN PUBLIC KEY-----
      MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA...
      -----END PUBLIC KEY-----
```

What a run does :

1. It first checks, on the node, that the public key is an RSA key of 2048 bits or more, that OpenSSL encrypts for it
   and with the options below, and that `/var/tmp` has room for the snapshot and its encrypted copy (twice the size of
   the etcd database, plus 1 GiB). A check that fails stops the run before the snapshot
2. It takes the snapshot with `cluster-backup.sh` of the node, as the script of the image does
3. It draws a random key of 256 bits for this backup and encrypts the files with it, with the `openssl` command of the
   node : AES-256-CBC, key and IV derived by PBKDF2 (SHA-256, 10000 iterations, salt of 16 bytes). The key of the backup
   is itself encrypted for the public key (RSA-OAEP with SHA-256). It only exists in clear in the memory of the job, and
   OpenSSL receives it in its environment, never on a command line
4. It removes the clear files, uploads the folder, then applies the retention

An encrypted backup is a folder `etcd-backup-<date>` of five files :

| File | Content |
| --- | --- |
| `snapshot_<date>.db.enc`, `static_kuberesources_<date>.tar.gz.enc` | The two files of the backup, encrypted with the key of this backup |
| `SHA256SUMS.enc` | The checksums of the two clear files, encrypted the same way, to check them once decrypted |
| `backup.key.enc` | The key of this backup, encrypted for the public key |
| `DECRYPT.txt` | The commands that decrypt this backup, and the fingerprint of the public key it was encrypted for |

Nothing leaves the node in clear : a folder is uploaded only when it holds nothing but these files. A backup that cannot
be encrypted stays on the node, the job fails and the alerts fire. A backup that an earlier run left on the node,
encrypted or not, is encrypted if needed and uploaded by the next run on that node ; `keep_pending` applies as it does
without encryption.

What it needs :

- `retention_mode: prune` or `none`. With `lifecycle` the script of the image uploads the files itself, so the chart
  refuses to render `encryption` with it. With `none`, an expiration rule set on the bucket by other means still applies
- OpenSSL 3.2 or later on the control plane nodes, for the `-saltlen` option of `openssl enc` : a salt of 16 bytes is
  what PBKDF2 requires on a node in FIPS mode. RHCOS ships it since OpenShift 4.19 ; on an older node the run stops at
  its first check, before the snapshot
- Nothing more in the image : it still provides `bash`, `jq` and the MinIO client, and OpenSSL is the one of the node

What it does not do :

- It does not change the backups already in the bucket : the clear ones stay readable until the retention deletes them,
  or until you delete them
- It protects the confidentiality of the backups, not their authenticity. A public key is public : whoever can write in
  the bucket can still delete a backup or put another one in its place, as without encryption. `SHA256SUMS` detects a
  damaged or incomplete file, nothing more
- It does not hide the snapshot from the node : while a run encrypts it, the clear snapshot is in `/var/tmp/etcd-backup`,
  where only root of that node reads it, as with the script of the image

**Without the private key, no backup can be restored.** Keep it in a vault, with a copy somewhere else, and decrypt one
backup after the installation and after every change of key (see [Decrypt a backup](#decrypt-a-backup)).

To change the key pair, put the new public key in the values : the next backups are encrypted for it. Keep the previous
private key as long as the bucket holds backups encrypted for it. The log of every run and the `DECRYPT.txt` of every
backup give the fingerprint of the public key that was used.

## Procedures

### Trigger a backup manually

```bash
oc -n etcd-backup create job \
  --from=cronjob/etcd-backup etcd-backup-manual-$(date +%s)
oc -n etcd-backup logs -f job/etcd-backup-manual-...
```

With `retention_mode: prune` or `none`, with `keep_pending` or with `encryption`, the lines of the chart script are
prefixed with `[etcd-backup]` in the log and tell how the run ended : retention applied, backup waiting on the node
after a failed upload, expiration rule refused by the object store, or backup that could not be encrypted.

### Create the key pair of the encryption

On an administration machine, never on the cluster :

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out etcd-backup-private.pem
openssl pkey -in etcd-backup-private.pem -pubout -out etcd-backup-public.pem
openssl pkey -in etcd-backup-private.pem -pubout -outform DER | sha256sum
```

`etcd-backup-public.pem` is the value of `etcdBackup.encryption.publicKey` ; it is not a secret. `etcd-backup-private.pem`
goes in a vault and nowhere else : not in the cluster, not in Git, not in a values file. The last command prints the
fingerprint of the key pair, the one that the log of every backup and every `DECRYPT.txt` show.

### Prepare a restore

Restoring etcd takes the whole cluster back to the time of the backup, and stops the control plane while it runs :
it is the last resort, for a lost quorum or the deletion of something critical, and it is never started by this
chart. The chart only does the part that can be automated safely : finding the backup and bringing it on a control
plane node.

1. Ahead of any incident, set `etcdRestore.enabled: true`. It renders the CronJob `etcd-restore`, which is suspended
   and never runs by itself.
2. When a restore is needed, and as long as the API server answers, create a job from it and read its log :

    ```bash
    oc -n etcd-backup create job --from=cronjob/etcd-restore etcd-restore-$(date +%s)
    oc -n etcd-backup logs -f job/etcd-restore-...
    ```

    The restore pod is privileged and uses the ServiceAccount of the backup : whoever can create a pod, or a job from
    this CronJob, with that ServiceAccount in the namespace `etcd-backup` is privileged on the control plane. Keep that
    right for the cluster administrators only.

    The job lists the backups of the bucket, downloads the one named by `etcdRestore.backup` (by default the most
    recent complete one) in `<etcdRestore.directory>/<name of the backup>` on a control plane node, checks the size
    of the two files, and prints the name of the node and the restore command. It only reads the bucket, and only
    writes in that directory. An encrypted backup is downloaded encrypted, with its key file, its checksums and its
    `DECRYPT.txt`, which the log copies : decrypt it on the node before the next steps (see
    [Decrypt a backup](#decrypt-a-backup)).
3. To choose another backup without changing the values, set `SX_RESTORE_BACKUP` on the job (`list` only prints
   the backups) :

    ```bash
    oc -n etcd-backup create job --from=cronjob/etcd-restore etcd-restore-manual --dry-run=client -o yaml | oc set env --local -f - SX_RESTORE_BACKUP=etcd-backup-2026-01-31T00:00:07+00:00 -o yaml | oc -n etcd-backup create -f -
    ```

4. Run the restore by hand, with the node named in the log as the recovery host and the directory printed by the
   job as the backup directory. The procedure changes between OpenShift versions : follow the section about
   restoring the cluster to a previous state of
   [Backing up and restoring etcd data](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/etcd/backing-up-and-restoring-etcd-data),
   in the documentation of the version of the cluster. In OpenShift 4.22, in short : open an SSH session on every
   control plane node first, stop etcd with `disable-etcd.sh` where the procedure tells to, run on the recovery host

    ```bash
    sudo -E /usr/local/bin/cluster-restore.sh '/home/core/assets/etcd-restore/<name of the backup>'
    ```

    then follow the cluster with `oc adm wait-for-stable-cluster`. The backup must come from the same z-stream
    release as the cluster.
5. Once the cluster is restored, delete the directory of the node, which holds the encryption keys of etcd :
   `sudo rm -rf /home/core/assets/etcd-restore`.

Run steps 1 and 2 once after the installation : it proves that the keys read the bucket and that a complete backup
comes back on a node, without touching etcd. With `encryption`, decrypt that backup too, then delete the directory : a
backup that nobody can decrypt is not a backup.

### Decrypt a backup

The private key never has to come on the cluster : it decrypts the key of one backup, where it is kept, and only that
key of 64 characters goes to the node.

1. Get the five files of the backup : on a control plane node with [Prepare a restore](#prepare-a-restore), or on any
   machine with an S3 client.
2. Where the private key is kept, decrypt the key of the backup. `backup.key.enc` can be read in the bucket, or on the
   node :

    ```bash
    ssh core@<node> sudo cat '/home/core/assets/etcd-restore/<name of the backup>/backup.key.enc' > backup.key.enc
    openssl pkeyutl -decrypt -inkey etcd-backup-private.pem -pkeyopt rsa_padding_mode:oaep -pkeyopt rsa_oaep_md:sha256 -pkeyopt rsa_mgf1_md:sha256 -in backup.key.enc -out backup.key
    ```

3. In the directory of the backup, as root on a node, run the commands of its `DECRYPT.txt` : one `openssl enc -d`
   per file, which asks for a password (paste the content of `backup.key`), then `sha256sum -c SHA256SUMS`, which must
   answer `OK` for the two files.

    ```bash
    sudo -i
    cd '/home/core/assets/etcd-restore/<name of the backup>'
    cat DECRYPT.txt
    ```

4. Delete `backup.key` wherever it was written. The directory now holds the two clear files next to the encrypted ones :
   `cluster-restore.sh` only takes the clear ones.

The decrypted files hold every secret of the cluster : when the decryption was only a check, delete them at once.

### Restore when the API server is down

Without API server no job can start. Download one backup folder from a machine that reaches the object store, with
any S3 client, copy it on the recovery host, then follow the same procedure. With the AWS CLI :

```bash
aws s3 cp --recursive --endpoint-url https://s3.example.com s3://my-bucket/etcd-backup-2026-01-31T00:00:07+00:00/ ./etcd-restore/
scp -r ./etcd-restore core@<recovery host>:/home/core/
```

The backup directory of the procedure is then `/home/core/etcd-restore`. It must hold the two files of **one** backup,
and nothing else that looks like a snapshot : `cluster-restore.sh` takes the last snapshot it finds there. An encrypted
backup comes with its five files : decrypt it in that directory first (see [Decrypt a backup](#decrypt-a-backup)).

## Deploy with ArgoCD

This chart does not deploy any operator, so only two Applications are needed.

### AppProject

```bash
git clone https://github.com/startxfr/helm-repository.git
cd helm-repository/charts/cluster-etcdbackup/examples/argocd/
oc apply -k .
```

### Applications

| Application                  | Wave   | Enabled flags                                      | Destination   |
| ---------------------------- | ------ | -------------------------------------------------- | ------------- |
| `cluster-etcdbackup-project` | `"1"`  | `project.enabled: true`, `etcdBackup.enabled: false`, `etcdRestore.enabled: false` | `etcd-backup` |
| `cluster-etcdbackup-app`     | `"10"` | `project.enabled: false`, `etcdBackup.enabled: true`, `etcdRestore.enabled: false` | `etcd-backup` |

The S3 credentials must be provided either through an existing secret (`etcdBackup.s3_secret.secretName`)
or by overriding the values of the `cluster-etcdbackup-app` Application.

Set `etcdRestore.enabled: true` in the `cluster-etcdbackup-app` Application to keep the restore preparation ready
(see [Prepare a restore](#prepare-a-restore)) : a suspended CronJob does not degrade the health of the Application.

## History

| Release  | Date       | Description                                                       |
| -------- | ---------- | ----------------------------------------------------------------- |
| 21.3.3   | 2026-06-26 | Initial release of the etcd backup CronJob chart                  |
| 21.3.278 | 2026-10-21 | Align name, icon, metadata, sync-waves and docs to conventions   |
| 21.3.300 | 2026-10-21 | Add new charts and align all to this release |
| 21.3.309 | 2026-10-27 | Adding new charts perconna and align all to v21.3.309 |
| 21.3.321 | 2026-11-05 | Adding external secret management |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support |
| 21.3.377 | 2026-11-19 | full repository release: aligned pins, ArgoCD source fix, schemas and docs |
| 21.3.379 | 2026-11-19 | conventions wave: spelling, READMEs, ArgoCD examples and values-app, oauth switch |
| 21.3.389 | 2026-11-19 | full repository release: HTTPS dependency URLs, dependency-ordered release, schema guard, docs and examples |
| 21.3.390 | 2026-11-20 | full repository release: test fix, keepalived README, aligned pins |
| 21.3.392 | 2026-11-21 | full repository release: chaos-pipeline run parameters and authenticated health check, aligned pins |
| 21.3.397 | 2026-11-21 | stable repository release 21.3.397: all charts aligned, unifai delegation cap documentation |
| 21.3.398 | 2026-11-21 | project: dockercfg existingSecret; chaos-pipeline: empty default for scenarios, optional ClusterOperator final check; chaos schemas regenerated |
| 21.3.410 | 2026-11-22 | full repository release: README conventions (Values files, Deploy with ArgoCD), conventions page |
| 21.3.412 | 2026-11-22 | full repository release: internal pins on the previous published version (ADR-0006) |
| 21.3.416 | 2026-11-23 | stable update: chart fixes (project, cluster-mongo, cluster-oadp, cluster-pipeline, cluster-machine, example-catalog); cluster-dvo accepts the grafana keys next to its historical keys, which keep priority |
| 21.3.418 | 2026-11-23 | commit a stable release of all charts |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.476 | 2026-12-13 | Pin the third-party etcd backup image by digest and document the trust decision |
| 21.3.478 | 2026-12-15 | Retention without the S3 lifecycle API, S3 alias and alert, encryption of the backups on the node, and a restore preparation |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
