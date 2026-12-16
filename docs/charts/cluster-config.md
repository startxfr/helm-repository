# ![cluster-config](https://helm-repository.readthedocs.io/en/latest/img/cluster-config.svg "Cluster Chart : Config") Cluster Chart : Config
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--config-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+config+startx)

This helm chart is used to create a personnalized cluster configuration with various cluster level components configured as required.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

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
helm show chart startx/cluster-config
```

### 4. Install this chart

```bash
helm install cluster-config startx/cluster-config
```

## Default values

Complete deployment of a project with the following characteristics :

- 1 **ClusterAutoscaler:** named **default** that is disabled by default but could enable autoscaling with the following limits
  - No lest than **4 cores**
  - No lest than **16Gi RAM**
  - No lest than **2 nodes**
  - No more than **40 cores**
  - No more than **160Gi RAM**
  - No more than **20 nodes**
  - Cluster could **scale down**
- 1 **ClusterVersion:** named **version** that is disabled by default but could enable and is related to
  - The **candidate** channel
  - The **4.5** version
- 1 **Secret:** named **alertmanager-main** that configure
  - The **PagerDutyStartx** receiver as default alert receiver using the startx pagerDutty key (fake ;)
  - An api endpoint pointing to the **_api_endpoint_** endpoint
- 1 **ImagePruner:** named **cluster** that define an image prunner that will
  - Run every **15min** but is **suspended**
  - Preserve **5 failed** history
  - Preserve **5 successful** history
- 1 **namespace:** named **openshift-operators-redhat** to host redhat operators

```bash
# base configuration running default configuration
helm install cluster-config startx/cluster-config
```

## Values files

- **startx** : Startx cluster default configuration with 30min enabled image prunnning scheduling, pagerdutty alert enabled and cluster auto-scaling topped to 64 core and 400Gi RAM consumed (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx.yaml))

```bash
helm install cluster-config startx/cluster-config -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-config startx/cluster-config -f <file>`) :

- [values-cdf-poc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-cdf-poc.yaml) : against `values-startx.yaml`: differ on 27 keys, by top-level key: `monitoring` (11), `project` (8), `context` (3), `projectSosReport` (3), ...
- [values-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-mg.yaml) : against `values-startx.yaml`: differ on 14 keys, by top-level key: `monitoring` (11), `ingresscontroller` (1), `project` (1), `projectSosReport` (1)
- [values-ppmc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-ppmc.yaml) : against `values-startx.yaml`: differ on 23 keys, by top-level key: `monitoring` (10), `project` (6), `projectSosReport` (3), `context` (2), ...
- [values-prgmk.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-prgmk.yaml) : against `values-startx.yaml`: differ on 19 keys, by top-level key: `monitoring` (10), `project` (5), `projectSosReport` (2), `clusterversion` (1), ...
- [values-startx-elastic.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx-elastic.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 110 keys, by top-level key: `project` (26), `operatorElastic` (24), `monitoring` (14), `projectSosReport` (14), ...
- [values-startx-loki.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx-loki.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 110 keys, by top-level key: `project` (26), `operatorLoki` (24), `monitoring` (14), `projectSosReport` (14), ...
- [values-startx-operator.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx-operator.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 115 keys, by top-level key: `project` (26), `operatorSosReport` (22), `operatorGlobal` (15), `monitoring` (14), ...
- [values-startx_noinfra-elastic.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx_noinfra-elastic.yaml) : context `startx/default/infra`; against `values-startx-elastic.yaml`: differ on `operatorElastic.subscription.operator.config.infra` (true → false)
- [values-startx_noinfra-loki.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx_noinfra-loki.yaml) : context `startx/default/infra`; against `values-startx-loki.yaml`: differ on `operatorLoki.subscription.operator.config.infra` (true → false)
- [values-startx_noinfra-operator.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx_noinfra-operator.yaml) : context `startx/default/infra`; against `values-startx-operator.yaml`: differ on `operatorGlobal.operatorGroup.enabled` (false → true)
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-config/values-startx_noinfra.yaml) : context `startx/default/infra`; same values as `values-startx.yaml`

## Cluster monitoring

The `monitoring` block manages the `cluster-monitoring-config` ConfigMap of the `openshift-monitoring`
namespace (platform Prometheus and Alertmanager) and, with `monitoring.userWorkload.enabled`, the
`user-workload-monitoring-config` ConfigMap of the `openshift-user-workload-monitoring` namespace.
Both ConfigMaps replace any existing configuration, which is validated by the monitoring admission
webhook of OpenShift 4.19+: unknown keys and the reserved external labels `prometheus`,
`prometheus_replica` and `cluster` are rejected, this is why the cluster name is exposed as
`cluster_name`. Dashboards, alert routes or remote write relabelings keyed on the former `cluster`
external label must be updated to `cluster_name` when upgrading an existing deployment.

```yaml
monitoring:
  enabled: true
  infra_enabled: false
  storageClass: ocs-storagecluster-ceph-rbd   # block RWO storage class of the cluster
  storageSize: "50Gi"                          # per Prometheus replica (2 PVC)
  storageSizeAlert: "5Gi"                      # per Alertmanager replica (2 PVC)
  retentionPeriod: 15d
  retentionSize: 40GB                          # about 80% of storageSize
  enableUserWorkload: true
  externalLabels:
    custom:
      site: paris
  userWorkload:
    enabled: true
    retentionPeriod: 7d
    storageSize: "10Gi"
```

| Key                                   | Default        | Description                                                                                   |
| ------------------------------------- | -------------- | --------------------------------------------------------------------------------------------- |
| monitoring.enabled                    | `false`        | Manage the cluster-monitoring-config ConfigMap                                                |
| monitoring.infra_enabled              | `false`        | Deploy the monitoring components (except node-exporter) on the infra nodes                    |
| monitoring.storageClass               | `gp3-csi`      | Storage class of the Prometheus and Alertmanager persistent volumes                           |
| monitoring.storageSize                | `20Gi`         | Size of the Prometheus persistent volume (one per replica)                                    |
| monitoring.storageSizeAlert           | `5Gi`          | Size of the Alertmanager persistent volume (one per replica)                                  |
| monitoring.enableUserWorkload         | `false`        | Enable the monitoring of user-defined projects                                                |
| monitoring.retentionPeriod            | `7d`           | Prometheus data retention duration                                                            |
| monitoring.retentionSize              | `""`           | Prometheus maximum data size on disk (ex: `40GB`), empty keeps only the time-based retention  |
| monitoring.resources                  | 200m / 2Gi     | Resource requests and limits of the Prometheus pods                                           |
| monitoring.externalLabels.contextLabels | `true`       | Add the `scope`, `environment` and `cluster_name` labels from the deployment context          |
| monitoring.externalLabels.custom      | `{}`           | Additional external labels (reserved keys are rejected)                                       |
| monitoring.remoteWrite                | `[]`           | Remote write endpoints of the platform Prometheus                                             |
| monitoring.alertmanager.enabled       | `true`         | Deploy the platform Alertmanager                                                              |
| monitoring.extraConfig                | `{}`           | Additional cluster-monitoring-config settings added as-is (managed keys must not be repeated) |
| monitoring.userWorkload.enabled       | `false`        | Manage the user-workload-monitoring-config ConfigMap (requires `enableUserWorkload`)          |
| monitoring.userWorkload.retentionPeriod | `24h`        | Data retention duration of the user workload Prometheus                                       |
| monitoring.userWorkload.retentionSize | `""`           | Maximum data size on disk of the user workload Prometheus                                     |
| monitoring.userWorkload.storageClass  | `""`           | Storage class of the user workload Prometheus volume (empty uses `monitoring.storageClass`)   |
| monitoring.userWorkload.storageSize   | `10Gi`         | Size of the user workload Prometheus persistent volume (one per replica)                      |
| monitoring.userWorkload.resources     | `{}`           | Resource requests and limits of the user workload Prometheus pods                             |
| monitoring.userWorkload.extraConfig   | `{}`           | Additional user-workload-monitoring-config settings added as-is                               |

Switching from the default ephemeral storage to persistent volumes restarts the Prometheus and
Alertmanager pods: the metrics history and the active silences are lost. Growing `storageSize` later
does not resize existing PersistentVolumeClaims.

## API server and encryption of etcd

The `api` block manages `APIServer/cluster`, the object that carries the serving certificate of the API endpoint, the
audit profile of the API servers and the encryption of etcd. `api.enabled` is the switch of the whole object; the three
settings below do not depend on each other. With their default values the object is rendered as it always was: the
named certificate and the `Default` audit profile.

| Key                     | Default   | Description                                                                                                  |
| ----------------------- | --------- | ------------------------------------------------------------------------------------------------------------ |
| api.enabled             | `false`   | Manage `APIServer/cluster`                                                                                   |
| api.certificate.enabled | `true`    | Render the named certificate (`api.url`, `api.name`) and its Secret or ExternalSecret                        |
| api.audit.profile       | `Default` | Audit profile: `Default`, `WriteRequestBodies`, `AllRequestBodies` or `None` (**`None` removes the audit trail** of the API servers); empty renders no profile |
| api.encryption.type     | `""`      | Encryption of etcd: `aesgcm` or `aescbc` to encrypt, `identity` to decrypt; empty: not managed by this chart |

To encrypt etcd on a cluster that keeps the default certificate of its API endpoint:

```yaml
api:
  enabled: true
  certificate:
    enabled: false
  encryption:
    type: aesgcm
```

To add the encryption where this chart already manages the certificate, set the type in the same `api` block:

```yaml
externalSecretDefaults:
  secretStoreRef:
    name: vault-backend
api:
  enabled: true
  url: api.mycluster.example.com
  externalSecret:
    enabled: true
    remoteRefs:
      tls.crt:
        key: ocp/certificates/api
        property: tls.crt
      tls.key:
        key: ocp/certificates/api
        property: tls.key
  encryption:
    type: aesgcm
```

With a type set, OpenShift encrypts the Secrets, ConfigMaps, Routes and OAuth tokens stored in etcd. It creates the
keys, rolls out the API servers one control plane node at a time, then rewrites every existing object: 20 minutes or
more on a cluster in use, during which the API of a cluster with three control plane nodes stays available. The keys
are then rotated every week by OpenShift.
Follow [Encrypt etcd on a cluster in use](#encrypt-etcd-on-a-cluster-in-use) the first time.

What to know before setting it:

- **One owner.** `APIServer/cluster` holds the three settings, so `api.enabled` belongs to one Application only (see
  [Ownership of the cluster singletons](#ownership-of-the-cluster-singletons)). A second owner that applies the object
  without the encryption removes it, and etcd is decrypted, then encrypted again at the next sync of the first one.
  The Compliance Operator is such an owner when its remediations are applied automatically: the remediation of the
  rule `api-server-encryption-provider-cipher` writes `aescbc` in the same field, unless its variable is changed. Use
  the same type on both sides.
- **Take over what the cluster has.** Before the first sync, read the object (`oc get apiserver cluster -o yaml`) and
  give the chart the same values: the encryption type when one is set, the audit profile when it is not `Default` (or
  an empty `api.audit.profile` to leave it alone), and `api.certificate.enabled: false` when the cluster has no
  certificate of its own. A different type starts a migration of the whole database.
- **Never empty the type once it is set.** A field that is no longer rendered is removed from the object by Helm, by
  `oc apply` and by ArgoCD, and an absent type means `identity`: etcd is decrypted. To decrypt on purpose, set
  `identity`.
- **Turning `api.enabled` off does not decrypt.** OpenShift refuses the deletion of `APIServer/cluster`, so a tool
  that prunes reports an error and the object keeps its settings. Keep the block enabled once the chart owns it.
- **Synced does not mean encrypted.** The Application is synced as soon as the object is applied; the encryption goes on
  in the background. Only the `Encrypted` conditions of the procedure tell that it is done.
- **Backups.** Do not back up etcd while the first encryption runs: the backup could be partly encrypted. Once etcd is
  encrypted, the static resources archive of every etcd backup holds the keys: both files are needed to restore, and
  whoever reads both reads every Secret.

## Ownership of the cluster singletons

The resources of this chart are cluster singletons: `openshift-monitoring/cluster-monitoring-config`, the
`HelmChartRepository` list, the image pruner, the registry and ingress settings, the cluster autoscaler, the cluster
proxy or `APIServer/cluster`. A cluster has one of each, so exactly **one** owner must render them. Two owners (two Applications, or this chart
and another one) overwrite each other and make the Application permanently OutOfSync.

A consumer that already manages one of these resources itself must leave the matching flag `false`: for example
`monitoring.enabled` for `cluster-monitoring-config`, which is `false` by default. Enable a feature only in the one
Application that owns it.

## Procedures

### Encrypt etcd on a cluster in use

The encryption is done online and needs no migration of your own, but it restarts the API servers and rewrites every
Secret and ConfigMap: plan it, and do not run it during an update of the cluster, a MachineConfig rollout or the
maintenance of a control plane node.

1. Check that the cluster is healthy and idle: every operator available, none progressing or degraded, no update
   running.

    ```bash
    oc get clusteroperators
    oc get clusterversion
    ```

2. Read what the cluster already has, and look for another writer of the encryption type:

    ```bash
    oc get apiserver cluster -o jsonpath='{.spec}{"\n"}'
    oc get complianceremediations -A | grep encryption
    ```

3. Take an etcd backup, and make sure that none runs before step 6.
4. Set `api.encryption.type` in the Application that owns the `api` block, then sync it. The encryption starts with
   the sync.
5. Wait until the three API servers report `EncryptionCompleted` (`EncryptionInProgress` until then):

    ```bash
    oc get kubeapiserver cluster -o jsonpath='{.status.conditions[?(@.type=="Encrypted")].reason}{"\n"}'
    oc get openshiftapiserver cluster -o jsonpath='{.status.conditions[?(@.type=="Encrypted")].reason}{"\n"}'
    oc get authentication.operator.openshift.io cluster -o jsonpath='{.status.conditions[?(@.type=="Encrypted")].reason}{"\n"}'
    ```

6. Take a new etcd backup: it is the first one that restores an encrypted etcd.

Changing the type later (`aescbc` to `aesgcm` for example) migrates the whole database again: follow the same steps.

### Decrypt etcd

Set `api.encryption.type: identity`, never an empty value, and follow the same steps: the conditions end on
`DecryptionCompleted`. Every Secret is then stored in clear again.

## Deploy with ArgoCD

This chart configures multiple cluster domains. Deploy one ArgoCD Application per domain.

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-config/examples/argocd/
oc apply -k .
```

### Applications

## External secrets

Secrets rendered from values can come from an external store (Vault, AWS
Secrets Manager...) through the [External Secrets Operator](https://external-secrets.io)
instead. With `externalSecret.enabled: true` in one of the sections below, the
chart renders an `ExternalSecret` producing the very same Secret, so the objects
that reference it (`APIServer`, `IngressController`, image registry, monitoring)
are unchanged. Without `externalSecret`, the chart keeps rendering the Secret
from the values.

| Section | Secret produced (namespace) | Required keys |
| ------- | --------------------------- | ------------- |
| `api.externalSecret` | `api.name` (openshift-config, `kubernetes.io/tls`) | `tls.crt`, `tls.key` |
| `ingresscontroller.list[].certificate.externalSecret` | `<name>-ingress-cert` (openshift-ingress, `kubernetes.io/tls`) | `tls.crt`, `tls.key` |
| `alertmanager.externalSecret` | `alertmanager-main` (openshift-monitoring) | `alertmanager.yaml` |
| `registryconfig.externalSecret` | `image-registry-private-configuration-user` (openshift-image-registry) | `REGISTRY_STORAGE_S3_ACCESSKEY`, `REGISTRY_STORAGE_S3_SECRETKEY` |

```yaml
externalSecretDefaults:
  secretStoreRef:
    name: vault-backend
    kind: ClusterSecretStore
api:
  enabled: true
  url: api.mycluster.example.com
  externalSecret:
    enabled: true
    remoteRefs:
      tls.crt:
        key: ocp/certificates/api
        property: tls.crt
      tls.key:
        key: ocp/certificates/api
        property: tls.key
```

An `externalSecret` block accepts `secretStoreRef` and `refreshInterval`
(defaults: `externalSecretDefaults`), `remoteRefs` (map of secret key to ESO
`remoteRef`) and the raw ESO fields `data`, `dataFrom` and `template` (e.g. to
build `alertmanager.yaml` from individual keys). Rendering fails when no store
is set or when a required key is not provided.

## History

| Release  | Date       | Description                                                                                            |
| -------- | ---------- | ------------------------------------------------------------------------------------------------------ |
| 16.19.59 | 2024-12-09 | Align all chart to the 16.19.59 release |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.12 | 2026-06-18 | Update context version to 4.21.3, loki operator to v6.5.1, add multi-app ArgoCD deployment examples |
| 21.3.14 | 2026-06-18 | Improve cluster-config options |
| 21.3.278 | 2026-08-14 | add centigpu |
| 21.3.300 | 2026-10-21 | Add new charts and align all to this release |
| 21.3.309 | 2026-10-27 | Adding new charts perconna and align all to v21.3.309 |
| 21.3.321 | 2026-11-08 | Monitoring: configurable retention size, resources, external labels (cluster_name replaces the reserved cluster label), remote write, Alertmanager toggle, extra settings and user workload monitoring storage. With monitoring.enabled the rendered ConfigMap changes: metricsServer and monitoringPlugin replace k8sPrometheusAdapter, label app.kubernetes.io/name ends with -monitoring- |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support |
| 21.3.377 | 2026-11-19 | full repository release: aligned pins, ArgoCD source fix, schemas and docs |
| 21.3.379 | 2026-11-19 | conventions wave: spelling, READMEs, ArgoCD examples and values-app, oauth switch |
| 21.3.389 | 2026-11-19 | full repository release: HTTPS dependency URLs, dependency-ordered release, schema guard, docs and examples |
| 21.3.390 | 2026-11-20 | full repository release: test fix, keepalived README, aligned pins |
| 21.3.392 | 2026-11-21 | full repository release: chaos-pipeline run parameters and authenticated health check, aligned pins |
| 21.3.397 | 2026-11-21 | stable repository release 21.3.397: all charts aligned, unifai delegation cap documentation |
| 21.3.410 | 2026-11-22 | full repository release: README conventions (Values files, Deploy with ArgoCD), conventions page |
| 21.3.412 | 2026-11-22 | full repository release: internal pins on the previous published version (ADR-0006) |
| 21.3.416 | 2026-11-23 | stable update: chart fixes (project, cluster-mongo, cluster-oadp, cluster-pipeline, cluster-machine, example-catalog); cluster-dvo accepts the grafana keys next to its historical keys, which keep priority |
| 21.3.418 | 2026-11-23 | commit a stable release of all charts |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.478 | 2026-12-15 | Encrypt etcd through the APIServer configuration of the api block |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
