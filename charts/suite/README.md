# ![suite](https://helm-repository.readthedocs.io/en/latest/img/suite.svg "Cluster Chart : La Suite numerique") Cluster Chart : La Suite numerique

[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_suite-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=suite+startx)

This helm chart is used to install the operator of [La Suite numerique](https://lasuite.numerique.gouv.fr) (lsn-operator v0.10.0: Docs, Drive and Messages, and an opt-in file scanner) at the cluster level
and, optionally, to declare its `SuitePlatform` and its `Suite`.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

> **Note**: lsn-operator is not in the Red Hat catalogs. The chart adds its own file based catalog (`CatalogSource`, image pinned by digest) and subscribes to the channel
> `candidate-v0` with the dependency chart `operator`. The operator works in `AllNamespaces` mode only.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

- OpenShift 4.22 (lsn-operator v0.7.0 was tested on 4.22).
- The operator does not install its infrastructure. Before a `Suite` or a `SuitePlatform` is created: cert-manager (`cluster-certmanager`), CloudNativePG (`cluster-cloudnativedb`, `AllNamespaces`),
  the OpenSearch operator and its SCC (`cluster-opensearch`) and, for a managed Keycloak, the Red Hat build of Keycloak operator in the platform namespace (`cluster-rhbk`, `OperatorGroup` targeting that namespace).
- The S3 Secret of a `Suite` (`credentialsSecretRef`, default name `lasuite-s3`) is created outside Git, in the namespace of the `Suite`. This chart only refers to its name.
- **Known gaps on OKD.** The Red Hat build of Keycloak operator (`rhbk-operator`) is only in the `redhat-operators` catalog, which OKD does not have: the managed Keycloak of a `SuitePlatform` has no operator to run it there.
  The community Keycloak operator (`community-operators`) is allowed by the values of `cluster-rhbk` (package, channel and catalog are values) and lsn-operator accepts either operator, but this combination is **untested**
  (to be checked by the La Suite platform team). CloudNativePG comes from `community-operators` on OKD, not from `certified-operators`: set `cnpgSource` (root) or `operator.subscription.operator.source.name` of `cluster-cloudnativedb` accordingly.
- With Argo CD: manage only the operator install and the `SuitePlatform` and `Suite` resources, use **annotation** tracking (`argocd.resourceTrackingMethod: annotation`)
  and never name an Application after an app resource (`docs`, `drive`, `messages`, `filescanner`, `<suite>-valkey-*`): the operator creates everything below the custom resources, and the app charts
  set `app.kubernetes.io/instance` to the app name, which is the default tracking label of Argo CD, so a label tracked Application of the same name would claim and prune the objects of the operator.

## What the chart renders

| Switch                  | Renders                                                                                                      | Sync wave |
| ----------------------- | ------------------------------------------------------------------------------------------------------------ | --------- |
| `project.enabled`       | the `lasuite-operator` namespace (chart `project`)                                                           | -10       |
| `catalogSource.enabled` | `CatalogSource` `lsn-operator` in `openshift-marketplace`, image pinned by digest                            | -7        |
| `operator.enabled`      | `OperatorGroup` (all namespaces) and `Subscription` `lsn-operator` (channel `candidate-v0`, starting CSV `lsn-operator.v0.10.0`, `Automatic`) | -6, -5 |
| `suitePlatform.enabled` | the cluster scoped `SuitePlatform` (`SkipDryRunOnMissingResource`, the CRD comes with the operator)         | 15        |
| `suite.enabled`         | the `Suite` in `suite.namespace` (default: the namespace of the release), release `2027.1.0-alpha.12`        | 30        |

Nothing is rendered by default: every switch is `false`. `installPlanApproval` is `Automatic`: a catalog that moves is followed.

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
helm show chart startx/suite
```

### 4. Install this chart

```bash
helm install suite startx/suite -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-startx.yaml
```

## Default values

With the default values the chart renders nothing: every switch is `false`, so the Applications of a GitOps tool each turn on the part of their wave.

```bash
# base configuration, renders nothing
helm install suite startx/suite
```

## Values files

- **startx** : the catalog, the `OperatorGroup` and the `Subscription` of the operator in the `lasuite-operator` namespace (created by the chart), STARTX "infra" context (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-startx.yaml))

```bash
helm install suite startx/suite -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-startx.yaml
```

- **demo** : a `SuitePlatform` and a `Suite` (Docs, Drive and Messages in one realm) with neutral placeholders (`example.com`, bucket names, endpoint) to replace, see [values-demo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-demo.yaml)

```bash
helm install lasuite-demo startx/suite -n lasuite-demo-suite -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-demo.yaml
```

### Other values files

- [values-aoa-lasuite.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-aoa-lasuite.yaml) : the root of La Suite numerique (`root.enabled: true`, neutral placeholder variables), see the section La Suite root

Values files without a detailed section above (each one is a complete set of values for `helm install suite startx/suite -f <file>`) :

- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/suite/values-startx_noinfra.yaml) : same context and namespace as `values-startx.yaml` but no switch on, used by the ArgoCD Applications under `examples/argocd/`

## Values dictionary

### catalogSource

| Key                        | Default                                | Description                                                  |
| -------------------------- | -------------------------------------- | ------------------------------------------------------------ |
| `catalogSource.enabled`    | `false`                                | create the `CatalogSource`                                   |
| `catalogSource.hooked`     | `false`                                | activate the manager as a helm hook                          |
| `catalogSource.name`       | `lsn-operator`                         | name of the `CatalogSource`, the source of the `Subscription` |
| `catalogSource.namespace`  | `openshift-marketplace`                | namespace of the `CatalogSource`                             |
| `catalogSource.displayName` | `La Suite numérique (STARTX)`         | name shown in the OperatorHub                                |
| `catalogSource.publisher`  | `STARTX`                               | publisher shown in the OperatorHub                           |
| `catalogSource.image`      | `quay.io/startx_lsn/lsn-operator-catalog@sha256:5154782b…` | catalog image, lsn-operator v0.10.0, pinned by digest |

### suitePlatform

| Key                      | Default    | Description                                                                                            |
| ------------------------ | ---------- | ------------------------------------------------------------------------------------------------------ |
| `suitePlatform.enabled`  | `false`    | create the `SuitePlatform` (cluster scoped)                                                            |
| `suitePlatform.hooked`   | `false`    | activate the manager as a helm hook                                                                    |
| `suitePlatform.name`     | `platform` | name of the `SuitePlatform`; the platform namespace takes the label `lasuite.startx.fr/platform=<name>` |
| `suitePlatform.wave`     | `"15"`     | Argo CD sync wave                                                                                      |
| `suitePlatform.spec`     | see file   | `spec` of the `SuitePlatform`, validated by the CRD: platform namespace, managed Keycloak, PostgreSQL, Valkey, OpenSearch |

### suite

| Key                | Default      | Description                                                                         |
| ------------------ | ------------ | ----------------------------------------------------------------------------------- |
| `suite.enabled`    | `false`      | create the `Suite`                                                                  |
| `suite.hooked`     | `false`      | activate the manager as a helm hook                                                 |
| `suite.name`       | `suite`      | name of the `Suite`                                                                 |
| `suite.namespace`  | `""`         | namespace of the `Suite` (default: the namespace of the release)                    |
| `suite.wave`       | `"30"`       | Argo CD sync wave                                                                   |
| `suite.spec`       | see file     | `spec` of the `Suite`, validated by the CRD: platform, release, domain, identity, apps, object storage |

`suite.spec.apps.fileScanner.enabled` turns on the file scanner (ClamAV) of a `Suite`. The field exists in the `Suite` CRD of lsn-operator since v0.7.0 (default `false`); the chart now sets it explicitly to `false` in `values.yaml` and `values-demo.yaml`. According to the lsn-operator v0.8.0 release notes the scanner is opt-in, requests about 3 GiB of memory per `Suite` and runs on `amd64` only. What v0.8.0 adds is that the operator creates `NetworkPolicy` objects for the suites: its ClusterServiceVersion asks for the `networking.k8s.io` `networkpolicies` rights, which v0.7.0 does not.

The default release of the `Suite` is `2027.1.0-alpha.12`, given as the plain version (the `Suite` CRD of lsn-operator v0.10.0 refuses the `version@sha256:...` form; it is accepted from v0.11). It is the content of `2027.1.0-alpha.11` (same charts, same images, same values and capabilities, `minOperatorVersion` 0.8.0) published again from the `main` branch of lsn-operator: `alpha.1` to `alpha.11` were published from `devel` and carry the signing identity `suite-releases.yml@refs/heads/devel`, `alpha.12` carries `suite-releases.yml@refs/heads/main`.

A `Suite` that already exists keeps its release until it is moved. Move it with an ordinary upgrade (with its backup before the upgrade when the `Suite` has backups configured, and no app restarts, the charts and images being the same):

```bash
kubectl -n <namespace> patch suite <name> --type merge -p '{"spec":{"version":"2027.1.0-alpha.12"}}'
```

This step is required before you install an operator from v0.11, which by default (`--release-signature=enforce`) refuses the releases that are not signed from `main`; the cluster admin can set `warn` or `off`. The operator of this chart stays v0.10.0.

### project and operator

Values of the [project chart](https://helm-repository.readthedocs.io/en/latest/charts/project) (`project.enabled` is `false`, namespace `lasuite-operator`) and of the
[operator chart](https://helm-repository.readthedocs.io/en/latest/charts/operator) (`operator.enabled` is `false`): package `lsn-operator`, channel `candidate-v0`, source `lsn-operator`,
`installPlanApproval: Automatic`, `csv: lsn-operator` with `subscription.version: v0.10.0` (starting CSV `lsn-operator.v0.10.0`), and an `OperatorGroup` with `target: all-ns`.

The `Subscription` is `Automatic`: the catalog is pinned by digest, but when this chart installs a new catalog digest (as it does with lsn-operator v0.10.0, security fixes) the clusters that run the chart follow it and upgrade the operator on their own. In the channel `candidate-v0` the operator goes from v0.8.1 to v0.10.0 directly (v0.10.0 skips v0.8.1).

## Argo CD health checks

[`examples/argocd-health.yaml`](https://github.com/startxfr/helm-repository/tree/master/charts/suite/examples/argocd-health.yaml) holds the Lua health checks that the sync waves of an app of apps need (base Lua library only):

| Resource                         | Healthy when                                  | Degraded when                          |
| -------------------------------- | --------------------------------------------- | -------------------------------------- |
| `SuitePlatform` (lasuite.startx.fr) | `Available=True`                           | `Degraded=True`                        |
| `Suite` (lasuite.startx.fr)      | `Available=True` and `AppsReady=True`         | `Degraded=True`                        |
| `Subscription` (OLM)             | installed (rule of Argo CD 3.5)               | failed resolution, InstallPlan or catalog |
| `Application` (argoproj.io)      | the health of the Application                 | the Application is degraded            |

```bash
oc patch argocd openshift-gitops -n openshift-gitops --type merge --patch-file examples/argocd-health.yaml
```

`--patch-file` replaces `spec.resourceHealthChecks` and sets annotation tracking: merge the lists if the ArgoCD resource already has some. The `cluster-argocd` chart sets the same list with `argocd.resourceHealthChecks`
and `argocd.resourceTrackingMethod`. `tests/suite/argocd-health.sh` runs the checks on sample objects with a Lua interpreter and no library but the base one.

## La Suite root

With `root.enabled: true` (set by `values-aoa-lasuite.yaml`), the chart renders only the AppProject `lasuite` and the 15 Applications
of the La Suite root, all in the namespace `root.vars.argocdNamespace`. The variables come from the parent Application, in
`valuesObject: {root: {vars: {...}}}`, and must be given there, not on the command line. The ten variables have no default and are all
required: `domain`, `platformNamespace`, `suiteNamespace`, `platformName`, `s3SecretName`, `s3Endpoint`, `argocdNamespace`, `cnpgSource`,
`s3Region` and `bucketPrefix`. A forgotten one fails the render, instead of rendering a default that would change the namespaces, the
buckets or the endpoint. The rules of each variable are in `templates/_root.tpl`. The render refuses a root with another switch enabled,
a string for `root.enabled`, `root.vars` with `root.enabled` not true, `application` or `argocd_project` at the top level of the values
(the old root of cluster-argocd: its variables go under `root.vars`), a variable that is unknown, empty or invalid, and a platform or
Suite namespace that does not start with `lasuite-`. The Applications of the root run chart `suite` at `{{ .Chart.Version }}`, with
`root.enabled: false` on each of them, so the root never recurses.

The root moved here from cluster-argocd. The AppProject and the Application names are unchanged (`lasuite`, `lasuite-*`), so Argo CD
adopts them. To switch an installed root, do this on the parent Application. Its children keep their names, and the resources finalizer
deletes what they deploy, so never delete and recreate the parent. If the parent is itself managed (an app of apps, an ApplicationSet,
or a git source that holds it), make the change in that managing source, with its automated sync and selfHeal turned off, and never
create a second parent.

1. Turn automated sync off on the parent, not only prune: `argocd app set <parent> --sync-policy none` (or in the managing source).
2. Patch the source of the parent: chart `suite`, the `targetRevision` set to the published version of chart suite that the parent pins
   (a version that is in the index, not a version that was never published), `valueFiles` `values-aoa-lasuite.yaml`, and the ten
   variables moved from `application.vars` to `root.vars`: domain, platformNamespace, suiteNamespace, platformName, s3SecretName,
   s3Endpoint, argocdNamespace, cnpgSource, s3Region, bucketPrefix. Copy every live value of the old root, because none of them has a
   default any more.
3. Run `argocd app diff <parent>`. The expected differences are these, and only these: the parent starts from chart cluster-argocd
   21.3.501 (its source before the move) and points to chart suite; the five Applications that ran chart `cluster-lasuite` now run
   chart `suite` (the `helm.sh/chart` labels and the `generated-by` annotation follow); `helm.values` of all 15 Applications becomes
   `helm.valuesObject` (a string becomes a mapping: Argo CD updates each child spec once); `root.enabled: false` and the revision of
   the five children; the AppProject destinations `lasuite-*` become the two exact namespaces of `root.vars.platformNamespace` and
   `root.vars.suiteNamespace` (with the fixed ones); and the RHBK version. Anything else: stop, and do not sync.
4. Sync by hand, then turn automated sync back on.
5. The RHBK operator moves from v26.6.9-opr.2 to v26.6.10-opr.1 at that sync: the operator subscription is upgraded by it. The RHBK
   operator subscription of the root is `v26.6.10-opr.1` in channel `stable-v26.6`, with `installPlanApproval: Automatic`. Whether the
   stable-v26.6 channel of the redhat-operators catalog carries that version is **not verified** here.

**Pins of a live parent (stable-keep).** The children read `suite` at the version of the root, from the stable index only, and
`make stable-keep` keeps the two latest versions of chart suite. So a root that pins a suite version older than that window stops
resolving, which fails closed. Who adds the version that a live parent pins: the person who migrates the parent. When: before the next
`make stable-keep` after the root moves. How: written literally, in `argocd_pins` of `charts/cluster-argocd/values-aoa-lasuite.yaml`,
as two lines, `- chart: suite` then `  rev: 'X.Y.Z'`, because stable-keep only reads literal pins. That file is the tombstone of
cluster-argocd: it goes away when release line 22 opens, and then its `argocd_pins` move to a values file of cluster-argocd that
stable-keep reads, in the same two-line form. The refusal of the tombstone does not depend on these pins: a tombstone that holds pins
still fails the render.

## Deploy with ArgoCD

Deploy `suite` with one AppProject and three Applications, sharing the AppProject `suite`:

| Application                   | Wave | Finalizer | Flags set to `true`                                         |
| ----------------------------- | ---- | --------- | ----------------------------------------------------------- |
| `suite-project`     | `1`  | no        | `project`                                                   |
| `suite-operator`    | `5`  | yes       | `catalogSource`, `operator`                                 |
| `suite-app`         | `10` | yes       | `suitePlatform`, `suite` (placeholder values: replace them) |

Every Application sets the other switches to `false` explicitly (an omitted switch causes a `SharedResourceWarning`).
The `-project` Application has no finalizer: a namespace slow to terminate would deadlock its deletion. Delete in the order `-app`, `-operator`, `-project`.
The `-operator` Application ignores the annotation `olm.providedAPIs` and `spec.upgradeStrategy` of the `OperatorGroup` (`RespectIgnoreDifferences=true`): OLM rewrites them after the install and `selfHeal` would fight it.
The `-app` Application of the example ships the placeholders of the chart (`example.com`, S3 endpoint and buckets): give it your own values (a values file or `helm.values`) and create the Secret `lasuite-s3` in the namespace `lasuite-suite` before its sync.
The AppProject allows the cluster scoped kinds of the chart only: `Namespace` and `SuitePlatform`. The `CatalogSource` lives in `openshift-marketplace`, which is one of its destinations.

```bash
git clone https://github.com/startxfr/helm-repository.git
cd helm-repository/charts/suite/examples/argocd/
oc apply -k .
```

The Applications read the chart from the Helm repository: `targetRevision: 21.3.x` follows the minor release, pin an exact version in production (ADR-0004).

## History

The rows below are the history of cluster-lasuite, the chart that chart suite continues (its last release is 21.3.501). Chart suite
starts at its first release, above 21.3.508.

| Release  | Date       | Description                                                                                                  |
| -------- | ---------- | ------------------------------------------------------------------------------------------------------------ |
| 21.3.430 | 2026-12-10 | Initial chart creation: lsn-operator v0.7.0 from its CatalogSource, optional SuitePlatform and Suite, Argo CD health checks |
| 21.3.439 | 2026-12-10 | lsn-operator v0.8.0, Suite release 2027.1.0-alpha.8, opt-in fileScanner disabled |
| 21.3.467 | 2026-12-11 | lsn-operator v0.8.1: golang.org/x/net security fix, Drive SDK values when the Suite runs Messages |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.471 | 2026-12-12 | Default Suite 2027.1.0-alpha.11 |
| 21.3.473 | 2026-12-13 | Security: lsn-operator v0.10.0 (results of its security audit, with the known limits that remain until v0.11: see its release notes), catalog pinned by digest, startingCSV lsn-operator.v0.10.0 |
| 21.3.474 | 2026-12-13 | Default Suite 2027.1.0-alpha.12 (signed from main); move existing Suites before an operator from v0.11 |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
| 21.3.509 | 2026-12-28 | First release of chart suite: the La Suite root and its 15 Applications, the continuation of cluster-lasuite; the parents of the root move here from cluster-argocd |
