# ![cluster-opensearch](https://helm-repository.readthedocs.io/en/latest/img/cluster-opensearch.svg "Cluster Chart : OpenSearch") Cluster Chart : OpenSearch

[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--opensearch-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+opensearch+startx)

This helm chart is used to deploy the [OpenSearch operator](https://github.com/opensearch-project/opensearch-k8s-operator) (opensearch-k8s-operator 3.0.14) on OpenShift,
with the cluster prerequisites that OpenSearch needs there: a SecurityContextConstraints, a node tuning profile and a ServiceAccount bound to that SCC in each namespace that holds an OpenSearch cluster.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

> **Note**: there is no OLM package for the OpenSearch operator. This chart installs it with the Helm chart of the project (dependency `opensearch-operator`, alias `operator`).
> It does not create any `OpenSearchCluster`: the application that needs OpenSearch creates its own (the La Suite numerique operator creates the one of each platform).

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

- cert-manager installed on the cluster before the operator: the certificate of the validation webhook is issued by cert-manager (`operator.webhook.certManager.enabled`, the `cluster-certmanager` chart installs it).
  Without cert-manager set `operator.webhook.enabled: false`, or the operator does not start.
- A node labelled `lsn.startx.fr/opensearch` before the OpenSearch cluster is created, when `tuned.enabled` is on: the tuning profile only applies to the labelled nodes.
- Namespaces of the OpenSearch clusters created by something else: `serviceAccountBindings.namespaces` lists them, the chart never creates them.

## What the chart renders

| Switch                       | Renders                                                                                                          | Sync wave |
| ---------------------------- | ---------------------------------------------------------------------------------------------------------------- | --------- |
| `project.enabled`            | the `opensearch-operator` namespace (chart `project`)                                                            | -10       |
| `operator.enabled`           | the OpenSearch operator: Deployment, CRDs (`opensearch.org/v1`), RBAC, webhook and its cert-manager certificate | per chart |
| `scc.enabled`                | SecurityContextConstraints `lsn-opensearch` (UID and fsGroup 1000, nothing else granted)                        | 1         |
| `tuned.enabled`              | `Tuned` `lsn-opensearch` in `openshift-cluster-node-tuning-operator`: `vm.max_map_count` on the labelled nodes    | 5         |
| `serviceAccountBindings.enabled` | per namespace of the list: ServiceAccount `opensearch`, Role `use-scc-lsn-opensearch`, RoleBinding            | 1 and 2   |

Nothing is rendered by default: every switch is `false`.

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
helm show chart startx/cluster-opensearch
```

### 4. Install this chart

```bash
helm install cluster-opensearch startx/cluster-opensearch -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-opensearch/values-startx.yaml
```

## Default values

With the default values the chart renders nothing: every switch is `false`, so the Applications of a GitOps tool each turn on the part of their wave.

```bash
# base configuration, renders nothing
helm install cluster-opensearch startx/cluster-opensearch
```

## Values files

- **startx** : the operator in the `opensearch-operator` namespace (created by the chart), with the SCC and the node tuning, STARTX "infra" context (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-opensearch/values-startx.yaml))

```bash
helm install cluster-opensearch startx/cluster-opensearch -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-opensearch/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-opensearch startx/cluster-opensearch -f <file>`) :

- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-opensearch/values-startx_noinfra.yaml) : same context and namespace as `values-startx.yaml` but no switch on, used by the ArgoCD Applications under `examples/argocd/`

## Values dictionary

### scc

| Key           | Default          | Description                                                                                      |
| ------------- | ---------------- | ------------------------------------------------------------------------------------------------ |
| `scc.enabled` | `false`          | create the SecurityContextConstraints (cluster scoped)                                           |
| `scc.hooked`  | `false`          | activate the manager as a helm hook                                                              |
| `scc.name`    | `lsn-opensearch` | name of the SCC. The operator that creates the OpenSearch clusters looks for this name: keep it |
| `scc.uid`     | `1000`           | UID, fsGroup and supplemental group the OpenSearch image runs with                               |
| `scc.userNamespaceLevel` | `AllowHostLevel` | host user namespaces policy (`AllowHostLevel` or `RequirePodLevel`); `""` leaves the field out on an OpenShift release without `userNamespaceLevel` |

### tuned

| Key                 | Default                    | Description                                                        |
| ------------------- | -------------------------- | ------------------------------------------------------------------ |
| `tuned.enabled`     | `false`                    | create the Tuned resource                                          |
| `tuned.hooked`      | `false`                    | activate the manager as a helm hook                                |
| `tuned.name`        | `lsn-opensearch`           | name of the Tuned resource and prefix of its two profiles          |
| `tuned.nodeLabel`   | `lsn.startx.fr/opensearch` | label of the nodes that run OpenSearch                             |
| `tuned.maxMapCount` | `262144`                   | value of `vm.max_map_count`                                        |

### serviceAccountBindings

| Key                                   | Default      | Description                                                                          |
| ------------------------------------- | ------------ | ------------------------------------------------------------------------------------ |
| `serviceAccountBindings.enabled`      | `false`      | create the ServiceAccount, Role and RoleBinding of each namespace                    |
| `serviceAccountBindings.hooked`       | `false`      | activate the manager as a helm hook                                                  |
| `serviceAccountBindings.serviceAccount` | `opensearch` | name of the ServiceAccount (the OpenSearchCluster sets `general.serviceAccount` to it) |
| `serviceAccountBindings.sccName`      | `""`         | name of the SCC the Role gives access to (default: `scc.name`)                       |
| `serviceAccountBindings.namespaces`   | `[]`         | namespaces that will hold an OpenSearch cluster (not created by this chart)          |

### project

Values of the [project chart](https://helm-repository.readthedocs.io/en/latest/charts/project): `project.enabled` is `false`, the namespace is `opensearch-operator`.

### operator

Values of the `opensearch-operator` chart, plus `operator.enabled` (`false`).

| Key                                       | Default                 | Description                                                                                      |
| ----------------------------------------- | ----------------------- | ------------------------------------------------------------------------------------------------ |
| `operator.enabled`                        | `false`                 | deploy the OpenSearch operator                                                                   |
| `operator.fullnameOverride`               | `opensearch-operator`   | fixed name of the operator objects (otherwise they carry the name of the Helm release)           |
| `operator.nameOverride`                   | `opensearch-operator`   | fixed value of the label `app.kubernetes.io/name` of the operator objects (otherwise the alias, `operator`) |
| `operator.manager.image.pullPolicy`       | `IfNotPresent`          | pull policy of the operator image                                                                |
| `operator.installCRDs`                    | `true`                  | install the OpenSearch custom resource definitions                                               |
| `operator.legacyAPI.enabled`              | `false`                 | support the deprecated `opensearch.opster.io/v1` API                                             |
| `operator.manager.extraEnv`               | `SKIP_INIT_CONTAINER`   | required on OpenShift: without it the operator adds a root init container that `restricted-v2` refuses |
| `operator.manager.loglevel`               | `info`                  | log level of the operator                                                                        |
| `operator.webhook.enabled`                | `true`                  | enable the validation webhooks                                                                   |
| `operator.webhook.certManager.enabled`    | `true`                  | issue the certificate of the webhook with cert-manager                                           |
| `operator.securityContext.runAsNonRoot`   | `true`                  | no fixed UID, the `restricted-v2` SCC assigns one                                                |

## Deploy with ArgoCD

Deploy `cluster-opensearch` with one AppProject and three Applications, sharing the AppProject `cluster-opensearch`:

| Application                    | Wave | Finalizer | Flags set to `true`        |
| ------------------------------ | ---- | --------- | -------------------------- |
| `cluster-opensearch-project`   | `1`  | no        | `project`                  |
| `cluster-opensearch-operator`  | `5`  | yes       | `operator`                 |
| `cluster-opensearch-app`       | `10` | yes       | `scc`, `tuned`             |

Every Application sets the other switches to `false` explicitly (an omitted switch causes a `SharedResourceWarning`).
The `-project` Application has no finalizer: a namespace slow to terminate would deadlock its deletion. Delete in the order `-app`, `-operator`, `-project`.
The `-operator` Application uses `ServerSideApply=true`: the `opensearchclusters` CRD is about 295 KiB (some 301,800 bytes as JSON), more than the 256 KiB (262,144 bytes) that client side apply can keep in its `last-applied-configuration` annotation. It also ignores the `caBundle` of the validation webhook, which cert-manager writes (`RespectIgnoreDifferences=true`).
The AppProject allows the cluster scoped kinds of the chart only: Namespace, SecurityContextConstraints, ClusterRole, ClusterRoleBinding, CustomResourceDefinition and ValidatingWebhookConfiguration.
Bind the SCC in the namespaces of your OpenSearch clusters with a fourth Application of this chart that sets only `serviceAccountBindings.enabled` and `serviceAccountBindings.namespaces`; each of these namespaces must be added to the `destinations` of the AppProject, which only allows `opensearch-operator`, `openshift-cluster-node-tuning-operator` and `openshift-gitops`.

```bash
git clone https://github.com/startxfr/helm-repository.git
cd helm-repository/charts/cluster-opensearch/examples/argocd/
oc apply -k .
```

The Applications read the chart from the Helm repository: `targetRevision: 21.3.x` follows the minor release, pin an exact version in production (ADR-0004).

## History

| Release  | Date       | Description                                                                                                                   |
| -------- | ---------- | ----------------------------------------------------------------------------------------------------------------------------- |
| 21.3.428 | 2026-12-10 | Create chart cluster-opensearch: OpenSearch operator 3.0.14 for OpenShift, SCC, node tuning and per-namespace ServiceAccount bindings |
| 21.3.430 | 2026-12-10 | Initial chart creation: opensearch-operator 3.0.14, SCC lsn-opensearch, Tuned vm.max_map_count, per-namespace ServiceAccount bindings |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.471 | 2026-12-12 | The SCC lsn-opensearch matches what the API stores (no Argo CD OutOfSync) |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
