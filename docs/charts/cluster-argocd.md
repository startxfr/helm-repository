# ![cluster-argocd](https://helm-repository.readthedocs.io/en/latest/img/cluster-argocd.svg "Cluster Chart : ArgoCD") Cluster Chart : ArgoCD
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--argocd-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+argocd+startx)

This helm chart is used to configure code ready argocd via it's operator and deploy a VM into Openshift.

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
helm show chart startx/cluster-argocd
```

### 4. Install this chart

```bash
helm install cluster-argocd startx/cluster-argocd
```

## Default values

Complete deployment of a project with the following characteristics :

- 1 **project:** named **openshift-gitops** with the following properties
  - 1 **LimitRange:** defined for this project
  - 1 **Quotas:** defined for this project
  - 3 **RBAC:** allowing **mygroup_example** to **edit** resources
- 1 **operator:** named **openshift-gitops-operator** configured with
  - The **gitops-1.22** channel
  - The **1.22.6** version
  - Deployed under the **openshift-operators** project
- 1 **argocd:** named **openshift-gitops**
- 1 **argocd_export:** every days
- 1 **argocd_project:** with **default** namespace declared
- 1 **argocd_application:** named **example-application** used to deploy an html example in **default** namespace

```bash
# base configuration running default configuration
helm install cluster-argocd startx/cluster-argocd
```

## Values files

- **startx** : [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx.yaml), ArgoCD cluster wide service configuration using the startx groups (dev, devops and ops)
- **startx_noinfra** : [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx_noinfra.yaml), same configuration with the example project and application named `startx-argocd-example-app` (instead of `cluster-admin` and `example-application`)
- **startx-gitops** : [values-startx-gitops.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx-gitops.yaml), startx gitops cluster wide configuration (component `gitops`)
- **startx-swm** : [values-startx-swm.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx-swm.yaml), the `values-startx.yaml` configuration for scope `client1`, environment `swm`
- **mg** : [values-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-mg.yaml), the `values-startx.yaml` configuration with the `gov-slow-retain` storage class and the `startx-argocd` project in `openshift-gitops`

```bash
helm install cluster-argocd startx/cluster-argocd -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx.yaml
```

### App of apps values files

`values-aoa-infra-*.yaml` deploy a set of ArgoCD applications (one `app-infra-<chart>` application per chart) from one release:

- [values-aoa-infra-all.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-all.yaml) : 65 applications
- [values-aoa-infra-default.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-default.yaml) : 11 applications
- [values-aoa-infra-mgmt.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-mgmt.yaml) : 29 applications
- [values-aoa-infra-min.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-min.yaml) : 7 applications

### La Suite numerique values files

`values-aoa-lasuite.yaml` is the root of La Suite numerique (an app of apps like `values-aoa-infra-*.yaml`, but flat and tested with exact chart versions): it deploys cert-manager,
CloudNativePG, the OpenSearch operator with its SCC and node tuning, the La Suite numerique operator (catalog and subscription), the Red Hat build of Keycloak operator in the platform
namespace, then the `SuitePlatform` and the `Suite`. `values-lasuite-gitops.yaml` is the file for the OpenShift GitOps of that cluster.

- [values-aoa-lasuite.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-lasuite.yaml) : rendered alone it produces the AppProject `lasuite` and 15 Applications, all in `openshift-gitops`, and nothing else (every other switch of the chart is `false`: no ArgoCD resource, no repository credential, no namespace, nothing cluster scoped).
  The parameters are `application.vars`, from a values file or a values object only (never an Argo CD parameter): `domain`, `platformNamespace`, `suiteNamespace`, `platformName`, `s3SecretName` and **`s3Endpoint`** (no default at all: a caller that forgets it gets a refusal, never a placeholder endpoint), plus `argocdNamespace` (default `openshift-gitops`: it must be the namespace of every Application and of the AppProject of the root), which has a default in the file and cannot be empty, and the optional `cnpgSource` (`certified-operators` or `community-operators`), `s3Region` and `bucketPrefix` (the defaults of the file are neutral placeholders: a caller that forgets one of the other required variables renders `example.com` and the placeholder names, so **every caller sets the six required variables**). No other name is accepted. The operator namespace is not a variable: it is `lasuite-operator`, created by an administrator before the first sync. `platformNamespace` and `suiteNamespace` are added to the destinations of the AppProject as exact names, and must start with `lasuite-` (see below). The three namespaces that the `-project` Applications label (`opensearch-operator`, the platform and the Suite namespaces) get the rights of Argo CD through `argocd.argoproj.io/managed-by: <argocdNamespace>`. `lasuite-operator`, `rhcertmanager-operator` and `default-cloudnativedb` do not carry it: there, the application controller is expected to act with its cluster-wide rights (not verified on a cluster).
  The Applications are templated (`templated: true`): `application.vars` reaches their destination namespace and their values. Each chart is a Helm repository source (`source.chart`) at an exact version.
- [values-lasuite-gitops.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-lasuite-gitops.yaml) : OpenShift GitOps v1.22.6 (channel `gitops-1.22`, `Automatic`, all namespaces `OperatorGroup` in `openshift-gitops-operator`) in a first pass (`operator.enabled=true`), then the same operator objects plus the ArgoCD resource `openshift-gitops` in a second pass (`operator.enabled=true` **and** `argocd.enabled=true`: the switch of the first pass stays on, turning it off would delete the `OperatorGroup` and the `Subscription`), with annotation tracking and the health checks of `Application`, `Subscription`, `SuitePlatform` and `Suite`. Use this file for both passes, never the chart defaults alone (they render the `Subscription` in `openshift-operators` and the `ConsolePlugin`, not the `OperatorGroup` in `openshift-gitops-operator`). The operator creates the ArgoCD resource `openshift-gitops/openshift-gitops` itself, without Helm ownership: before the second pass adopt it with the release name and namespace of the first pass (`oc label argocd.argoproj.io/openshift-gitops -n openshift-gitops app.kubernetes.io/managed-by=Helm --overwrite`, then `oc annotate argocd.argoproj.io/openshift-gitops -n openshift-gitops meta.helm.sh/release-name=<release> meta.helm.sh/release-namespace=<release namespace> --overwrite`). It must be applied before the first Application of the root exists: without the `Application` health check a wave does not wait for the previous one.

| Wave | Application                        | Chart                  | Namespace              | Switches set to `true`                                        |
| ---- | ---------------------------------- | ---------------------- | ---------------------- | ------------------------------------------------------------- |
| 1    | `lasuite-certmanager-project`      | `cluster-certmanager`  | `rhcertmanager-operator` | `project` (no finalizer)                                    |
| 2    | `lasuite-certmanager-operator`     | `cluster-certmanager`  | `rhcertmanager-operator` | `operator`                                                  |
| 3    | `lasuite-cloudnativedb-project`    | `cluster-cloudnativedb`| `default-cloudnativedb`  | `project` (no finalizer)                                    |
| 4    | `lasuite-cloudnativedb-operator`   | `cluster-cloudnativedb`| `default-cloudnativedb`  | `operator` (all namespaces, source `cnpgSource`)            |
| 5    | `lasuite-opensearch-project`       | `cluster-opensearch`   | `opensearch-operator`  | `project` (no finalizer)                                      |
| 6    | `lasuite-opensearch-operator`      | `cluster-opensearch`   | `opensearch-operator`  | `operator` (server side apply: the `opensearchclusters` CRD is about 295 KiB, over the 256 KiB annotation limit of client side apply) |
| 7    | `lasuite-opensearch-app`           | `cluster-opensearch`   | `opensearch-operator`  | `scc`, `tuned`                                                |
| 8    | `lasuite-project`                  | `cluster-lasuite`      | `lasuite-operator`     | `project` (no finalizer)                                      |
| 9    | `lasuite-operator`                 | `cluster-lasuite`      | `lasuite-operator`     | `catalogSource`, `operator`                                   |
| 10   | `lasuite-rhbk-project`             | `cluster-rhbk`         | `platformNamespace`    | `project` (no finalizer, label `lasuite.startx.fr/platform`, RoleBinding `lsn-operator-tenant`) |
| 11   | `lasuite-rhbk-operator`            | `cluster-rhbk`         | `platformNamespace`    | `operator` (the `OperatorGroup` targets the platform namespace) |
| 12   | `lasuite-opensearch-bindings-app`  | `cluster-opensearch`   | `platformNamespace`    | `serviceAccountBindings` (ServiceAccount, Role, RoleBinding)  |
| 15   | `lasuite-platform-app`             | `cluster-lasuite`      | `platformNamespace`    | `suitePlatform`                                               |
| 20   | `lasuite-suite-project`            | `cluster-lasuite`      | `suiteNamespace`       | `project` (no finalizer, label `lasuite.startx.fr/tenant-of`, RoleBinding `lsn-operator-tenant`) |
| 30   | `lasuite-suite-app`                | `cluster-lasuite`      | `suiteNamespace`       | `suite`                                                       |

The S3 Secret named by `s3SecretName` is created outside Git, in `suiteNamespace`. The two namespaces may already exist (the `-project` Applications adopt them, carry `Prune=false` and `Delete=false` and have no finalizer, so deleting
an Application, cascade included, never deletes a namespace). The `lasuite.startx.fr/platform` label of the platform namespace is set by the `lasuite-rhbk-project` Application with the value of `platformName`: the operator writes the same label, a different value makes the platform report a conflict.
Deletion is the reverse order: `lasuite-suite-app`, `lasuite-platform-app`, then the operators.
`values-app-cluster-opensearch.yaml` and `values-app-cluster-lasuite.yaml` are the usual generated files of the two charts (see below); they are not part of the root.

#### Enrolment of the namespaces (lsn-operator v0.11, lsn-operator ADR-0028)

From v0.11 the La Suite numerique operator reconciles a namespace only when it is **enrolled**, and the operator itself holds no namespace wide write right. The root enrols the two namespaces it creates:

| Namespace | Created by | Enrolment |
| --------- | ---------- | --------- |
| platform (`platformNamespace`) | `lasuite-rhbk-project` | the RoleBinding `lsn-operator-tenant`; the label `lasuite.startx.fr/platform: <platformName>`; **never** the label `lasuite.startx.fr/tenant-of` |
| Suite (`suiteNamespace`) | `lasuite-suite-project` | the RoleBinding `lsn-operator-tenant` **and** the label `lasuite.startx.fr/tenant-of: <platformName>` |

The RoleBinding binds the ClusterRole `lsn-operator-tenant` to one subject, the ServiceAccount `lsn-operator-controller-manager` of the operator namespace `lasuite-operator`, and nothing else (no `ClusterRoleBinding`, no `admin`, `edit` or `cluster-admin`). The two namespaces must differ: a Suite in its platform namespace is refused by the operator. `tests/lasuite/root.sh` checks all of this on the render with the in-repository charts (and, when `LASUITE_PINNED_DIR` names the packages of the pins, on the packages that the pins name, which Argo CD fetches by version from the public bucket: at runtime nothing checks a digest or a provenance, so integrity rests on nobody republishing a package under the same version, which this root and its test do not enforce, and on who can write the bucket: the publication rules of the repository refuse to replace a published object, but a party with write access to the bucket is not stopped by them. The test compares the sha256 of the five packages that it knows with `docs/repos/stable/index.yaml`, the index as of the last publish committed here: a consistency check of two files of the working tree, not a comparison with the index that the bucket serves (`index-guard.py` compares the new index with the served one at each publish, and `index.yaml` is replaced at each publish). Who can write the bucket: the owner's AWS profile, opened with MFA, and nobody else is meant to. Still open: no `helm verify` of the `.prov` files at test time, `root.sh` is not in `.tools/release-preflight.sh`, and the commits of `devel` are not signed), and that nothing else in the root refers to the tenant role: no other `RoleBinding` or `ClusterRoleBinding` of it, whatever its name and subjects, and no other binding of that ServiceAccount, as a ServiceAccount, as a User or through the groups of all ServiceAccounts.

**Who is trusted.** Whoever writes the values file or the `valuesObject` of the root has the trust of the root author: a second values file or a `valuesObject` replaces any key, the guard calls included. The guard stops mistakes and malformed or injected values; it stops a provider only when that provider can set nothing but `application.vars`. To get that, the caller writes a root Application whose `valuesObject` holds **only** `application.vars` (with `values-aoa-lasuite.yaml` as the values file of the chart), with no parameters and no other values file, and tests it on its side (that test is not in this repository). An Argo CD parameter is not a channel: parameters are passed to Helm as `--set`, and a comma in a value would add keys to the values (simulated with `helm --set`; the escaping of Argo CD itself was not verified); the caller refuses parameters.

**Each Application is frozen whole.** The 15 Applications of the root are compared with a table of sha256 that the chart ships in `templates/_lasuite.tpl` (`cluster-argocd.lasuiteValues`): the digest is the one of the JSON of the entry (`toJson`, keys sorted) as it is written in `values-aoa-lasuite.yaml`, so it covers the chart, the `rev`, the repository, the destination namespace, the wave, the finalizer, the project, the server, the `helm` text before `tpl`, the sync policy and the ignored differences, and any key that would be added (the `namespace` is not in the digest: the guard requires it to be `argocdNamespace`, which keeps another Argo CD namespace usable). One changed character, an added key, a chart moved to another of the five, a downgraded `rev`, a destination moved to a variable, an Application that is not one of the 15, and the render fails. The reference lives in the chart, not in a values file: a second values file, a `valuesObject` or an Argo CD parameter cannot override it, and the free part of the text is the `{{ .vars.NAME }}` that it holds, in the places it holds them, validated by the guard. This closes the path to cluster-admin through the project subchart of a child chart (a `ClusterRoleBinding` to any `ClusterRole` rendered from values) and the moves of the texts onto another chart, which would switch on its operator path (OperatorGroup, Subscription, ClusterRoles) in another namespace. To change an Application, a pin included, change `values-aoa-lasuite.yaml` and regenerate the table with `LASUITE_PRINT_DIGESTS=1 tests/lasuite/root.sh`; the test fails when the table is not the one of the shipped file, and a pin moves with a release of this chart. A release of `cluster-argocd` requires `tests/lasuite/root.sh` to pass (with `LASUITE_PINNED_DIR` set to the five packages of the pins): it is run by hand today, no CI job runs it and `release-preflight.sh` does not, so a stale table is caught by that run and by nothing else. **The inputs that stay free**: the values of `application.vars` (validated by the guard) and the order of the list. **Who may write the values** of the Application that deploys the root still matters: it can remove the AppProject and the project name of every Application, and then no guard runs.

The operator namespace is **not a variable**: it is `lasuite-operator`, an exact destination of the AppProject, created by a cluster administrator **before the first sync** (see below). A change of name is a chart change.

The render **fails** (guard `templates/_lasuite.tpl`, called by every Application of the root and by the AppProject named `lasuite`, so the guard also runs when no Application is rendered) when:

- a variable of `application.vars` is not one of those above, is not a string, holds a character other than printable ASCII (no space, no line break of any kind) or holds a quote, a brace or a backslash (it would end the `values` block of a helm string and add a key such as `valuesObject`);
- `platformNamespace`, `suiteNamespace`, `argocdNamespace`, `platformName`, `domain` or `s3SecretName` is empty or is not a valid name (`platformName` is also the name of the SuitePlatform), or an optional variable is set and is not valid: `cnpgSource` is `certified-operators` or `community-operators`; `s3Endpoint` is an `https://` URL with at least three labels whose last label starts with a letter (so a numeric or hexadecimal address such as `0x7f000001`, and a short in-cluster name such as `kubernetes.default`, are refused; the name is not resolved, so a three-label in-cluster name passes: the control is an egress NetworkPolicy) and is not `*.local`, `*.localhost`, `*.localdomain`, `*.home.arpa`, `*.internal`, `*.svc`, `*.cluster` or `*.pod`, with no port 0 and a port up to 65535, and **no path, no query and no fragment** (a path is where a token would go: the endpoint is the host, and the port when it is not 443). The endpoint must carry **no credential** (no `user:password@`, no token): it is copied into the specification of the Applications, which every reader of Argo CD sees. The name is not resolved: a DNS name may still resolve to an internal address, and an in-cluster MinIO needs a TLS endpoint with such a name; the control is an egress NetworkPolicy. The values of `s3Endpoint`, `s3SecretName`, `s3Region` and `bucketPrefix` are never printed in an error;
- `platformNamespace` or `suiteNamespace` is `default`, `kube-*`, `openshift*`, `cert-manager*`, the Argo CD namespace, the operator namespace, or a namespace used by the root or by the platform operators (`opensearch-operator`, `rhcertmanager-operator`, `default-cloudnativedb`, `cnpg-system`, `olm`, `operators`, `argocd`), or the two are equal: an empty namespace in the subject of a RoleBinding means the namespace of the binding itself, so a ServiceAccount of that name created by a tenant would get the role;
- `argocdNamespace` is not the namespace of every Application and of the AppProject of the root, or is one of the five fixed namespaces of the operators, `cert-manager*`, `cnpg-system`, `olm`, `operators`, `default`, `kube-*` or any name that starts with `openshift` other than `openshift-gitops` (`openshift-operators`, `openshift-gitops-operator`, `openshift-config`, `openshift-monitoring`...): the label `argocd.argoproj.io/managed-by` that it gives to the three namespaces labelled by the `-project` Applications (`opensearch-operator`, the platform and the Suite namespaces) makes the GitOps operator grant THAT instance its rights there, so it must be the instance that deploys the root. This is a check on the values, not a guarantee about who deploys the root;
- an Application is not a Helm repository source (`source.chart` is missing, or `source.path` is set), or its `rev` (or `targetRevision`) is not an exact `x.y.z` version (no range, no `*`, no branch, no pre-release), or it reads another repository than the stable index (`repo`, then `repoURL`, are read in the same order as the template reads them);
- an Application is **not what the file writes** (whoever writes the values file keeps the trust of the root author, see "Who is trusted"; for a root that the guard recognises, the guard still reads what the file writes and refuses any Application that is not the shipped entry, and a plausible edit that the list below refuses needs a patch of the guard): its `name` is not a DNS label that starts with `lasuite-`, of at most 51 characters (the stem of a label of 63; it must not overwrite the Application of another root), or two Applications of the list have the same name; its `source.chart` is not one of `cluster-certmanager`, `cluster-cloudnativedb`, `cluster-rhbk`, `cluster-lasuite` or `cluster-opensearch`; its `rev` has a leading zero (`21.03.474`); its `helm` string does not hold exactly one `values: |`, holds another key at the left margin (`valueFiles` makes the repo-server fetch a URL; `parameters`, `fileParameters`, `valuesObject` and `releaseName` bypass the checks on the values), a character other than printable ASCII and line feeds (YAML parsers break a line at CR, NEL, LS and PS, and `nindent` indents after a line feed only), or a template action other than `{{ .vars.NAME }}` (optionally `| default "literal"`, with no backslash), the guard call or a **non-trimming** one-line comment `{{/* ... */}}` (a trimming comment glues the next line to the previous one); for an Application of the AppProject `lasuite` the rendered `helm` is also parsed, and must be the key `values`, a string, and nothing else; its `destinationNamespace` is missing (an Application without it deploys to its own namespace) or is not one of the fixed namespaces of the operators, `lasuite-operator`, `{{ .vars.platformNamespace }}` or `{{ .vars.suiteNamespace }}`; its `syncPolicy` or `ignoreDifferences` holds a character other than printable ASCII and line feeds or a line that starts with `---` or `...`; its `syncPolicy` holds a top level key twice, a key other than `automated` (a mapping of `prune` and `selfHeal`), `syncOptions` and `retry` (`limit` from 0 to 20, `backoff` with `duration`, `factor` and `maxDuration`), lacks `CreateNamespace=false` or `FailOnSharedResource=true`, or holds an option other than those two, `RespectIgnoreDifferences=true` and `ServerSideApply=true` (`Replace=true`, `Force=true` and `PruneLast=true` are refused); or its `ignoreDifferences` has an entry outside the shipped (kind, path) pairs, per kind and not per Application: OperatorGroup (`/metadata/annotations/olm.providedAPIs`, `/spec/upgradeStrategy`), ValidatingWebhookConfiguration (`.webhooks[].clientConfig.caBundle`), Namespace (the three `pod-security.kubernetes.io` labels and `lsn.startx.fr/pod-security-set-by`), SuitePlatform and Suite (`/metadata/finalizers`). The `syncPolicy` and the `ignoreDifferences` of an Application of the AppProject `lasuite` are rendered from the parsed object (keys sorted), so that the output is exactly what the guard judged. **Plausible edits that are refused today**, each needs a patch of the guard: a `retry.limit` above 20, a sync option such as `SkipDryRunOnMissingResource=true`, `syncPolicy.automated.enabled`, an `ignoreDifferences` with `name` or `namespace`, the jq form `.webhooks[]?...`, `values: |-`, a comment of several lines in `helm`, and any change of an Application, a pin included (see "Who is trusted"). The `ignoreDifferences` of an Application of the root cannot hide the labels `argocd.argoproj.io/managed-by` and `lasuite.startx.fr/*`; the `resource.customizations` of the Argo CD instance are outside that rule. The text of the `values:` block of each Application is frozen (see "Who is trusted"), so these rules on `helm` are a second line behind the freeze. **Inputs that stay free**: the values of `application.vars`, and the order of the list. This has consequences, accepted with the decision that only `application.vars` is free: `s3Endpoint` may be any valid `https` host (whoever sets the variables chooses the object storage, the guard checks its form and refuses local and cluster names, it does not know which storage is the right one); `argocdNamespace` is free under the equality rule (it must be the namespace of every Application and of the AppProject, and not a namespace of the cluster or of the root); `platformNamespace` and `suiteNamespace` may name an existing `lasuite-*` namespace, the guard checks the form and the perimeter, not who owns it (see "What the guard does not check"); and a root with none of the three markers is generic (see "When the guard runs"). The **set** of the Applications is frozen too: `application.list` holds exactly the 15 names of the table, each once, so none can be dropped (a dropped `-project` Application leaves the namespaces without Namespace, labels, RoleBinding and `Prune=false`; a dropped Application with a finalizer is pruned and deletes what it deployed) or added. Every other field of an Application, the chart and the `rev` included, is frozen. Also free: the `description` of the AppProject, and the labels and annotations built from `context.*` and `nameOverride`; they are quoted values that label the objects, they do not change what is deployed (`versionOverride` is read by no template that this chart calls). The destinations of the AppProject are frozen: exactly the six of the chart, then `platformNamespace` and `suiteNamespace` taken from `application.vars`, each as one exact destination; an overlay cannot change them, and the AppProject keys `templated` and `guard: false` cannot be used to change that;
- `bucketPrefix` is longer than 54 characters, `s3Region` longer than 30, or `s3SecretName` is not an RFC 1123 subdomain (at most 253 characters, labels without a leading or trailing dash, no empty label);
- the **perimeter** is not the one of the chart: the AppProject is not the only one, or is not named `lasuite`, or is disabled; an Application is not in the AppProject `lasuite` or deploys to another cluster than the one of the instance; the AppProject carries a key, a `sourceRepos` (the stable index of the repository only), a `clusterResourceWhitelist` or a role that differs from the ones that the chart freezes (`templates/_lasuite.tpl`, `cluster-argocd.lasuiteProject`), so that an overlay that widens or narrows the AppProject fails, and a key that is missing falls back to a wildcard and fails too; or an Application reads another repository than that stable index; or the destinations are not the six of the chart plus the two namespaces of `application.vars` (a destination added, dropped, renamed or duplicated, one on another cluster, a key other than `namespace` and `server`, a `name`, a pattern such as `lasuite-*` or `*`, or a destination without namespace), or `platformNamespace` or `suiteNamespace` does not start with `lasuite-`; or the render switches `project`, `operator`, `argocd`, `argocd_repocreds` or `argocd_export` are on (the root renders nothing but the AppProject and the Applications).

**The perimeter: six frozen destinations of the AppProject, and the two namespaces of the variables.** The destinations of the AppProject `lasuite` are exact and closed: the five namespaces of the operators of the root and `lasuite-operator`, literal in `values-aoa-lasuite.yaml` and frozen by the guard, then `platformNamespace` and `suiteNamespace` taken from `application.vars` (the chart adds each one as one exact destination on the cluster of the instance, never a pattern). Argo CD itself refuses a sync to any other namespace. No pattern grants a name that is not in `application.vars`; to use other names an administrator changes the chart, not a value. The namespaced kinds that the children create are not restricted: the destinations of the AppProject and the guard are the limit. The AppProject has no destination in the Argo CD namespace (no child writes there).

`guard: true` on an AppProject is for the AppProject `lasuite` of this root only (it fails on any other project, since the guard validates the La Suite root); any AppProject named `lasuite`, in any values file of this chart, runs the guard, and so does every Application whose `project` is `lasuite`, with the AppProject disabled too. **When the guard runs** (owner decision): a template that renders nothing (`templates/lasuiteGuard.yaml`) includes it when `application.vars` is set, or when an AppProject is named `lasuite`, or when an Application is named `lasuite-*` (and every Application of the AppProject `lasuite` runs it too), whatever `argocd_project.enabled`, `application.enabled`, the project names and the `helm` text say. So `application.vars` is the variables of this root and nothing else: a generic root with its own variables is refused (an undeclared name). The guard requires `application.enabled` and `argocd_project.enabled` to be true: with `application.enabled: false` the root would render no Application, its parent Application would prune the 15 children, and those with a finalizer would delete what they deployed (and with both flags false it would render nothing at all). **A root with none of these three markers is a generic `cluster-argocd` root, not protected by the La Suite guard**: it can render Applications, the ArgoCD resource, a Subscription, a ConsolePlugin and, with the rbac of the project subchart on, a `ClusterRoleBinding` to any `ClusterRole` (`cluster-admin` included). The control for such a root is who writes its values, the parent Application and its AppProject. A values author who removes `application.vars` altogether and renames every Application and the AppProject has left the La Suite root for a generic one (see above): who may write the values of the Application that deploys the root is the control, not this guard.

A guard failure is a render failure of the root: Argo CD should show it as a `ComparisonError` on the Application that deploys the root, and its children keep their last applied specification (the Argo CD runtime was not tested here).

**What the guard does not check**: that a namespace exists, or who owns it. It stops a malformed or injected value; it cannot tell that `platformNamespace` is the namespace of another tenant, nor keep the right to create namespaces to administrators. A variable may still name an existing `lasuite-*` namespace that someone else owns: the destinations are exact, so the root reaches that namespace and no other one with that name, but the guard does not know who owns it (see the residual risk below).

**Residual risk, stated plainly.** On OpenShift a user who is allowed to create projects (the role `self-provisioner`) can create a namespace of any name that is not `openshift-*` or `kube-*` **before the first sync**, among them `lasuite-operator`, and become its administrator. Argo CD then **adopts** that namespace (`FailOnSharedResource` only stops the adoption of an object that another Application tracks, not of an untracked one), and the chart, the guard and the tests cannot prevent it. What closes it is, one of: an administrator creates the namespace before the first sync, `self-provisioner` is removed from the users, or an admission policy refuses these names. For `lasuite-operator` the consequence is severe: its administrator can run a pod as the ServiceAccount `lsn-operator-controller-manager`, which the operator bundle grants the permissions of the operator and, from v0.11, the tenant role in every enrolled namespace. The administrator of a namespace served by an `AllNamespaces` OperatorGroup (`lasuite-operator`, `default-cloudnativedb`) can also create a Subscription there, and so install an operator that runs cluster wide. OLM installs the `clusterPermissions` of a ClusterServiceVersion whatever its install mode, so the administrator of any namespace that holds an OperatorGroup (also `rhcertmanager-operator` and the platform namespace, in OwnNamespace mode) can likely create a Subscription whose ClusterServiceVersion gets cluster permissions; this was not verified on a cluster.

Through the variables the platform or the Suite can point at **any** `lasuite-*` namespace that a user created first (`lasuite-openshift-gitops` renders, and Argo CD adopts it): every caller creates and checks the namespaces that it names in `application.vars` as below, and the destinations are exact: a namespace is reached only under the name given in `application.vars`.

**Namespaces to create as an administrator before the first sync.** Every namespace this root deploys into or relies on that a self-provisioner can create: `lasuite-operator`, the platform namespace and the Suite namespace, and the namespaces of the operators of the root, `rhcertmanager-operator`, `default-cloudnativedb`, `opensearch-operator` and `cert-manager` (created by its operator, pre-create it all the same; the ServiceAccount of the OpenSearch operator is granted a cluster wide ClusterRole with create, get and delete on pods, secrets and serviceaccounts, checked on the render, so the administrator of its namespace can run a pod with it; CloudNativePG and cert-manager are of the same class through their ClusterServiceVersions, which was not checked). For each, before the first sync: `oc get namespace <name> -o jsonpath='{.metadata.annotations.openshift\.io/requester}'` is empty or names an administrator, and `oc get rolebindings -n <name>` holds nothing that you did not put there. The check is meaningful **only before the first sync**: the `project` subchart renders `openshift.io/requester: "project"` in the Namespace it manages, which overwrites the evidence. A renamed platform or Suite namespace stays where it was, enrolled, and the new one is enrolled too: remove the binding and the label of the old one on purpose. A rename is a lab-cluster check, not verified here: after a rename of `platformNamespace` or `suiteNamespace`, Argo CD may refuse to prune the objects of the old namespace as "not permitted in project", because the old name is no longer a destination of the AppProject. Try a rename on a lab cluster first.

**Upgrading an existing root.** What now fails the render (the render is refused, which Argo CD should report as a `ComparisonError`: its runtime was not tested here; nothing changes in the cluster): a name in `application.vars` that is not declared above (a caller that merges free-form values into the variables must stop doing it), a platform or Suite namespace that does not start with `lasuite-`, an `argocdNamespace` that is not the namespace of the Applications or is one of the five fixed namespaces of the operators, `cert-manager*`, `cnpg-system`, `olm`, `operators`, `default`, `kube-*` or any name that starts with `openshift` other than `openshift-gitops` (the `argocdNamespace` rule of the list above), an Application with a path source, a version range or a leading zero, an Application that is not what the file writes (the frozen entry, the name, chart, `destinationNamespace`, `syncPolicy` and `ignoreDifferences` rules of the list above), an `s3SecretName` that is not an RFC 1123 subdomain, a `bucketPrefix` or `s3Region` that is too long, an `s3Endpoint` that is `http`, has a path, a query or a fragment, has fewer than three labels or is a local or cluster name, and an AppProject whose `sourceRepos`, whitelist or roles differ from the chart. The AppProject destinations are no longer a choice of the values file: they are the six of the chart and the two namespaces of `application.vars` (the snippet below is complete and `tests/lasuite/root.sh` renders it). Restating the whole `argocd_project.list` entry with other destinations makes the render fail, so only a change of the chart changes them:

```yaml
application:
  vars:                 # the namespaces of your root: the chart adds them as the two exact destinations of the AppProject
    platformNamespace: lasuite-prod
    suiteNamespace: lasuite-prod-suite
```

In the snippet, `lasuite-prod` and `lasuite-prod-suite` are **examples**: they must be exactly the `application.vars.platformNamespace` and `application.vars.suiteNamespace` of your root (`lasuite-platform` and `lasuite-suite` with the defaults of the file), and "your own names" are those two namespaces. A caller who pastes the snippet with other names than its variables gets the refusal "must start with lasuite-" when the name does not start with `lasuite-`, and no destination of the snippet is taken from anything but the variables.

All 15 Applications use `FailOnSharedResource` (the shipped file; the guard refuses an Application without it): a namespace or a cluster object that another Argo CD Application already tracks stalls the sync of the root instead of being adopted. To release it: first set `Prune=false` on that object in the other Application (or turn its pruning off) and sync it, **then** remove the object from that Application; removing it first would prune, and delete, the namespace. A root whose Applications use a path source or a version range, or whose `argocdNamespace` is a fixed operator namespace, or whose Application is not what the file writes (see the list of refusals), fails to render after the upgrade: fix the values first. The test needs helm 3.14 or newer, and so does the Argo CD that renders the root (helm 3.12 fails in `tpl` on the templated strings).

- **Inert under v0.10.0.** The ClusterRole `lsn-operator-tenant` comes with the v0.11 bundle; until then the RoleBindings reference a role that does not exist and grant nothing, provided nobody else created a role of that name (next point). This root keeps the operator at v0.10.0: moving the catalog to v0.11 is a later release, after the enrolment is synced on every cluster (a Suite whose namespace is not enrolled is not reconciled).
- **Who owns the name of the ClusterRole.** Until v0.11, whoever creates a ClusterRole named `lsn-operator-tenant` first decides what the operator ServiceAccount gets in both namespaces (the AppProject allows `ClusterRole`, and the default application controller can create one). Before v0.11, `oc get clusterrole lsn-operator-tenant` must answer `NotFound`. After v0.11 the role must be the one of the operator bundle, and the ownership labels of Operator Lifecycle Manager alone prove nothing, since whoever created the role first can copy them: check that `olm.owner` is the name of the ClusterServiceVersion, that its rules are byte equal to the ones of the bundle, that it has no `aggregationRule` and no Argo CD tracking annotation, and that it was created at or after the installation of the ClusterServiceVersion.
- **`lasuite-operator` must exist, and belong to a cluster administrator, before wave 8.** The RoleBindings name the ServiceAccount `lsn-operator-controller-manager` of that namespace: whoever can create the namespace and that ServiceAccount (on OpenShift, any user allowed to create a project) gets the tenant rights in the platform and Suite namespaces once the ClusterRole exists (v0.11). Create it as an administrator before the first sync, then check who owns it: `oc get namespace lasuite-operator -o jsonpath='{.metadata.annotations.openshift\.io/requester}'` and `oc get rolebindings -n lasuite-operator`. `lasuite-project` then adopts it, with `Prune=false` and `Delete=false`: removing or renaming that Application, or deleting it with the cascade, never deletes it (a deliberate act of an administrator, with the two RoleBindings removed first). The RoleBindings carry `Prune=false` too, so they stay when the operator namespace is deleted: remove the two RoleBindings before deleting that namespace, and do not let anyone else recreate it. The preflight of the move to v0.11 is to check that the operator namespace holds the operator ServiceAccount and that no `lsn-operator-tenant` binding has a subject in another namespace.
- **Argo CD needs the right to create these RoleBindings.** While the ClusterRole `lsn-operator-tenant` does not exist (operator v0.10), the API server cannot compare its rules, so creating a RoleBinding to it needs `bind` on `clusterroles/lsn-operator-tenant` (the wildcard Role that the GitOps operator gives the application controller in a namespace labelled `argocd.argoproj.io/managed-by` is reported to include it; not tested here). The right was verified on one test cluster only, with a named `bind` rule; **no other cluster is verified**. It matters most for a restricted or namespaced Argo CD instance. Check it on yours, for each namespace, once it exists and carries the `managed-by` label: `oc auth can-i bind clusterroles/lsn-operator-tenant -n <namespace> --as=system:serviceaccount:<argocdNamespace>:<application controller ServiceAccount>`, then a server side dry run of a creation **under another name**, since the real binding exists after the first sync (`oc create rolebinding lsn-operator-tenant-check --clusterrole=lsn-operator-tenant --serviceaccount=lasuite-operator:lsn-operator-controller-manager -n <namespace> --dry-run=server`, with the same `--as`). Without the right, the sync of the `-project` Application applies the Namespace and its labels, then the API server refuses the RoleBinding (`Forbidden`, or `NotFound` on the ClusterRole): the namespace stays, is not enrolled, the sync of that Application stays failed, and the root stalls at wave 10 (the next wave waits for it). Once the ClusterRole exists (v0.11), the rights that `managed-by` gives in the two namespaces also allow it.
- **What the safety of this root rests on.** The default application controller of OpenShift GitOps was reported on a test cluster to be equivalent to cluster-admin (`bind`, `escalate`, `impersonate`; not checked here, and the report does not record the version; `values-lasuite-gitops.yaml` pins OpenShift GitOps v1.22.6): treat it as such. Whoever can write the Git source of these Applications, or create or sync Applications in this Argo CD, can grant any right. The AppProject `lasuite` gives its project role `admin` to the group `system:cluster-admins` only (the bare group `admin` of earlier versions is removed: anyone who opened these Applications in the Argo CD UI through the group `admin` now needs `system:cluster-admins`, or an administrator adds a role in the values file of the AppProject after changing the chart), and its whitelist includes `ClusterRole` and `ClusterRoleBinding`. The guard of the variables and the tests protect the root against a malformed or injected value, not against a hostile author of the root or of the Argo CD instance, and not against a member of the group `system:cluster-admins`.
- **What `tests/lasuite/root.sh` renders.** The in-repository charts by default. Every `project` subchart below 21.3.475 (the pinned packages and the `project` 21.3.467 and 21.3.470 that the in-repository charts depend on) has a `templates/dockercfg.yaml` that copies the registry user name, e-mail and password into `template.openshift.io/expose-*` annotations when a pull secret is configured; no chart of this root depends on 21.3.475. This root configures no pull secret, so nothing leaks, and the test fails if an Application sets a `dockercfg` (at any depth), or renders a Secret or an `expose-*` annotation. With `LASUITE_PINNED_DIR` (the five packages of the pins, fetched from the url of their entry in the index of the repository) the test compares the sha256 of each package with the digest of the index (written in the test) **before** rendering it, renders every Application from its package, and checks the RoleBinding and the labels of the two enrolment Applications: `cluster-certmanager` 21.3.418, `cluster-cloudnativedb` 21.3.418, `cluster-rhbk` 21.3.418, `cluster-lasuite` 21.3.474 and `cluster-opensearch` 21.3.471. The Argo CD runtime (partial sync, retries) was not tested.
- **Removing an enrolment is deliberate.** The six Namespaces of the root (operator, platform, Suite and the three of the operators) carry `Prune=false` and `Delete=false`, so deleting an Application, with the cascade of the CLI or of the UI, never deletes a Namespace nor the data that sits outside the objects of the Application (the S3 Secret, the volumes); deleting a Namespace is an administrator's act (`oc delete namespace`). The `-app` Applications have a finalizer: deleting `lasuite-platform-app` or `lasuite-suite-app` deletes the SuitePlatform or the Suite, and the operator then removes what it created. A cascade delete of a `-project` Application removes its RoleBinding (it carries `Prune=false` only), so the Namespace stays but is no longer enrolled until the Application is synced again. Removing a `-project` Application from `application.list` in Git, or deleting it without cascade, leaves the Namespace, its labels and the RoleBinding behind, no longer managed: delete them on purpose. `Prune=false` on the RoleBinding (set through `rbac.additionalAnnotations`, which is chart wide: it stays limited to the operator binding because each of the two Applications renders exactly one RoleBinding, which `tests/lasuite/root.sh` checks) covers the removal from the values: a binding that is no longer in the values stays, and its Application shows `OutOfSync` (requires pruning) until you remove it. To retire a Suite: remove `lasuite-suite-app` (or set `suite.enabled: false`) and wait until the Suite is gone, since `selfHeal` would recreate it, and delete the Suite before the binding (removing the binding while a `Retain` Suite exists holds it in deletion); **then** remove the `rbac` block and the label `lasuite.startx.fr/tenant-of` from the values and sync (client side apply removes the label; deleting the RoleBinding by hand first does nothing: `selfHeal` recreates it within seconds), then delete the RoleBinding (`oc delete rolebinding lsn-operator-tenant -n <namespace>`). The AppProject does not report orphaned resources (the report would list the S3 Secret that lives outside Git and the OpenShift defaults all the time): find every binding of the tenant role, whatever its name, with `oc get rolebindings,clusterrolebindings -A -o json | jq -r '.items[] | select(.roleRef.name=="lsn-operator-tenant") | "\(.kind) \(.metadata.namespace // "-")/\(.metadata.name) \([.subjects[]? | "\(.kind):\(.namespace // "")/\(.name)"] | join(","))"'` (the preflight of the move to v0.11 is to run it).
- **A referenced CloudNativePG cluster** (`spec.identity.keycloak.database.cnpgClusterRef`, not used by this root) lives in a namespace that needs the RoleBinding only. The root does not create it: enrol it with the admin script of the operator, `hack/onboard-namespace.sh --operator-namespace lasuite-operator --apply`, for that namespace. The script belongs to the `lsn-operator` repository, at the tag of the operator version in use: read it, and run it without `--apply` first to see what it would do. **Never** enrol the namespace of the CloudNativePG operator (`default-cloudnativedb`, `cnpg-system`), a namespace shared with other tenants, or a team namespace.
- On standard Kubernetes (not OpenShift) the operator sets the Pod Security labels `enforce`, `warn` and `audit` of the Suite namespace and its own annotation `lsn.startx.fr/pod-security-set-by`: `lasuite-suite-project` ignores exactly those four keys (`ignoreDifferences`), as a precaution: the manifests of this root do not set them, and the test fails if the list is wider.

### Values files of the other charts

`values-app-*.yaml` (84 files, one `values-app-<chart>.yaml` for each of the 83 charts with `examples/argocd/`, plus the variant `values-app-cluster-quaysec.yaml`) hold the `argocd_project` and `application` lists of that chart. They are generated by `.tools/generate-values-app.py` from `examples/argocd/` of the chart. Use one as a value file of `cluster-argocd` to deploy the chart, for example [values-app-cluster-quay.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-app-cluster-quay.yaml). `values-app-cluster-quaysec.yaml` is the `cluster-quay` one with `values-startx_noinfra-secvuln.yaml` (security scanning) instead of `values-startx_noinfra-quay.yaml`.

## AppProject options

`argocd_project.list` renders one `AppProject` per item, in the order of the list. Three fields have a permissive default
when they are not set; an explicit empty list is rendered as is and allows nothing:

| Key                        | Not set                              | Set                                                                            |
| -------------------------- | ------------------------------------ | ------------------------------------------------------------------------------ |
| `sourceRepos`              | `'*'`                                | the list, `[]` allows no repository                                            |
| `destinations`             | the project namespace, on any server | the list (a namespace starting with `!` is denied), `[]` allows no destination |
| `clusterResourceWhitelist` | every group and kind                 | the list, `[]` allows no cluster-scoped resource                               |
| `roles`                    | `[]`                                 | the list                                                                       |

The other fields of the `AppProject` spec are rendered as is when they are set, and left out otherwise: `description`,
`clusterResourceBlacklist`, `namespaceResourceBlacklist`, `namespaceResourceWhitelist`, `sourceNamespaces`,
`destinationServiceAccounts`, `permitOnlyProjectScopedClusters`, `syncWindows`, `orphanedResources`, `signatureKeys` and
`sourceIntegrity`. Use only the fields known by the ArgoCD release of the cluster.

**The role `admin` of the generated projects.** The `values-app-*.yaml` and `values-aoa-infra-*.yaml` files give the role `admin` of
their AppProject to the group `system:cluster-admins` only, with one policy: `p, proj:<project>:admin, *, *, <project>/*, allow`
(every right of Argo CD on the project: applications, logs, exec...; these projects allow every destination and every cluster
resource, so the role is close to cluster-admin through Argo CD). Earlier versions also gave it to the bare group `admin` (any
OpenShift user who could create or join a group of that name got it), carried `g, system:cluster-admins, role:admin` in the policies
of the project, and the four `values-aoa-infra-*.yaml` files wrote the subject `role:startx-admin`: all removed, in every values file of
this chart except `values-aoa-lasuite.yaml` (the AppProject `lasuite`, frozen by its guard, keeps its roles). **BREAKING:** a member of
the group `admin` who is not in `system:cluster-admins` loses the Argo CD UI and CLI rights on these projects (applications,
sync, logs, exec); check the groups of your users (`oc get group admin`) and the global policy of Argo CD (`policy.csv` of
`argocd-rbac-cm`) before the upgrade, and set `argocd_project.adminGroups` for a group that must keep them. A values file of
yours that holds a `g` line, another subject or an object of another project in a role now fails the render. To give the role
`admin` of every AppProject of the list to another group, set `argocd_project.adminGroups` (empty by default) after checking who can
join that group (`oc get group <name>`):

```yaml
argocd_project:
  adminGroups:
    - gitops-admins
```

A name of `adminGroups` holds letters, digits and `. _ @ -` only, at most 253 characters: no colon, so never `role:...`,
`proj:...` or `system:...` (`system:authenticated` would give the role to every user), and never `edit`, the default role of this
Argo CD (`rbac.defaultPolicy`), which every user holds. `adminGroups` is added to the role named exactly `admin` of each project (a
project without one is left as it is), and is refused with the AppProject `lasuite` or any AppProject with `guard: true` (their roles
are frozen).

**Every role is checked.** Argo CD writes the groups and policies of a role into its RBAC policy as CSV, and checks them only when
an AppProject is created or changed through its API; an AppProject applied by a sync is not checked. The chart checks them instead,
and the render fails on: a role name that is not letters, digits, `_` and `-`; a group that is not printable ASCII (Argo CD trims
Unicode spaces when it reads its CSV), holds a comma or a quote, starts or ends with a space, has more than 253 characters, holds a
wildcard (`* ? [ ]`), names every user or every ServiceAccount (`system:authenticated`, `system:unauthenticated`,
`system:serviceaccounts...`), or is another subject of the policy (`role:...`, `proj:...`, `edit`); a policy that is not
`p, proj:<project>:<role>, <resource>, <action>, <project>/<object>, allow|deny` for its own project and role, in printable ASCII
without a quote (a `g` line, another subject, or an object of another project); the action may carry a path
(`action/apps/Deployment/restart`, `update/*/Pod/*`). The AppProject `lasuite` is left to the La Suite guard.

Project of an application team, limited to the namespaces of the team and without cluster-scoped resources:

```yaml
argocd_project:
  enabled: true
  list:
    - name: team-a
      namespace: team-a-gitops
      description: Applications of team A
      sourceRepos:
        - https://git.example.com/team-a/*
      destinations:
        - server: https://kubernetes.default.svc
          namespace: team-a-*
      clusterResourceWhitelist: []
      namespaceResourceBlacklist:
        - group: ''
          kind: ResourceQuota
        - group: ''
          kind: LimitRange
      roles:
        - name: admin
          description: Administrators of the applications of team A
          policies:
            - p, proj:team-a:admin, applications, *, team-a/*, allow
          groups:
            - team-a
```

## Application, tracking and health check options

**Helm repository source.** An Application reads a git path by default (`source.path`, `source.repo`, `source.rev`). With
`source.chart` it reads a chart of a Helm repository instead: `source.repo` is the URL of the repository index (default: the
`stable` index of the STARTX repository), `source.rev` the **exact chart version** (required, the chart is the version
published at that time) and `path` is not rendered. A git tag stays possible: keep `source.path` and set `source.rev` to the tag.

```yaml
application:
  enabled: true
  list:
    - name: lasuite-operator
      source:
        chart: cluster-lasuite
        rev: 21.3.428
```

**Templated strings.** `application.vars` is a map of parameters. An Application that sets `templated: true` runs its
`destinationNamespace` and `helm` strings through the Helm `tpl` function, with `{{ .vars.<name> }}` replaced by
`application.vars.<name>`; an AppProject entry that sets `templated: true` does the same for its `destinations`. Without
`templated` the strings are rendered as they are, a literal `{{` stays a literal `{{`. One value can then be given once
(from a values file, or with `--set application.vars.domain=example.org` for a quick test; the La Suite root takes its variables from a values file or a values object only, see below) and reach every Application.

**ArgoCD resource.** `argocd.resourceTrackingMethod` (empty by default) is rendered as `spec.resourceTrackingMethod`; `annotation`
stops Argo CD from claiming an object by its labels, which is needed when the objects of an operator carry the same labels as
an Application. `argocd.resourceHealthChecks` (empty list by default) is rendered as `spec.resourceHealthChecks`: a list of
`{group, kind, check}` where `check` is a Lua script. Argo CD has no built-in health check for an `Application` since 1.8, so an
app of apps needs one to order its sync waves, and the custom resources of an operator have none either. Both keys are added
to the spec after `argocd.spec`; when `argocd.spec` is set it replaces the whole default spec, do not repeat them in it.

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `cluster-argocd` using three dedicated ArgoCD Applications - one per concern - all sharing the same AppProject.
The GitOps operator installs in the shared `openshift-operators` namespace. The `ArgoCD` CR deploys in `openshift-gitops`:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-argocd/examples/argocd/
oc apply -k .
```

The automated sync policy ensures ArgoCD reconciles each concern independently whenever the chart or values drift from the desired state.

### Chart version of the examples

The Applications of the `examples/argocd/` folders of every chart pull the Helm chart from the startx repository and use the
semver range `targetRevision: 21.3.x`, so that they follow the latest 21.3 release of the chart. Argo CD resolves the range at
each refresh: pin an exact version in production (ADR-0004). Examples that read a chart from a git `path` and a branch are
unchanged.

### Source of the generated Applications

The destination namespace of an Application (`spec.destination.namespace`) is `destinationNamespace`, which defaults to the namespace of the Application itself (`openshift-gitops`).

In `application.list[].source`, the repository is read from `repo` (or its alias `repoURL`, default `https://gitlab.com/startx1/helm.git`)
and the revision from `rev` (or its alias `targetRevision`, default `master`). The `values-app-*.yaml` files use these keys to pick the
`stable` branch. These keys read a git repository: to read a chart of a Helm repository instead (`source.chart`, with an exact
chart version in `rev`), see [Application, tracking and health check options](#application-tracking-and-health-check-options).

## History

| Release  | Date       | Description                                                                                                |
| -------- | ---------- | ---------------------------------------------------------------------------------------------------------- |
| 16.19.59 | 2024-12-09 | Align all chart to the 16.19.59 release |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.168 | 2026-06-23 | add pattern app-of-apps |
| 21.3.183 | 2026-06-23 | fix: convert literal YAML blocks to proper structures |
| 21.3.185 | 2026-06-24 | Improve schema |
| 21.3.186 | 2026-06-24 | Improve cluster-argocd options |
| 21.3.278 | 2026-08-14 | add centigpu |
| 21.3.300 | 2026-10-21 | Add new charts and align all to this release |
| 21.3.309 | 2026-10-27 | Adding new charts perconna and align all to v21.3.309 |
| 21.3.321 | 2026-11-05 | Adding external secret management |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support |
| 21.3.377 | 2026-11-19 | full repository release: aligned pins, ArgoCD source fix, schemas and docs |
| 21.3.379 | 2026-11-19 | conventions wave: spelling, READMEs, ArgoCD examples and values-app, oauth switch |
| 21.3.389 | 2026-11-19 | full repository release: HTTPS dependency URLs, dependency-ordered release, schema guard, docs and examples |
| 21.3.390 | 2026-11-20 | full repository release: test fix, keepalived README, aligned pins |
| 21.3.391 | 2026-11-21 | chaos charts: krkn v5.2.15, new chaos-pipeline chart, security fixes for litmus and monkey; breaking, see README migration notes |
| 21.3.392 | 2026-11-21 | full repository release: chaos-pipeline run parameters and authenticated health check, aligned pins |
| 21.3.397 | 2026-11-21 | stable repository release 21.3.397: all charts aligned, unifai delegation cap documentation |
| 21.3.398 | 2026-11-21 | project: dockercfg existingSecret; chaos-pipeline: empty default for scenarios, optional ClusterOperator final check; chaos schemas regenerated |
| 21.3.410 | 2026-11-22 | full repository release: README conventions (Values files, Deploy with ArgoCD), conventions page |
| 21.3.412 | 2026-11-22 | full repository release: internal pins on the previous published version (ADR-0006) |
| 21.3.416 | 2026-11-23 | stable update: chart fixes (project, cluster-mongo, cluster-oadp, cluster-pipeline, cluster-machine, example-catalog); cluster-dvo accepts the grafana keys next to its historical keys, which keep priority |
| 21.3.418 | 2026-11-23 | commit a stable release of all charts |
| 21.3.419 | 2026-11-23 | values-app-chaos.yaml regenerated from the chaos examples: names and sync policies kept, AppProject chaos-all narrowed (1 repository, 9 cluster kinds); README sentence on targetRevision restored |
| 21.3.430 | 2026-12-10 | Helm repository sources, tracking and health check options, templated Applications, La Suite numerique root values |
| 21.3.438 | 2026-12-10 | Package the 21.3.430 content, 21.3.438 had been bumped in git without a package |
| 21.3.439 | 2026-12-10 | OpenShift GitOps defaults move to gitops-1.22 / v1.22.6, two passes of values-lasuite-gitops.yaml documented |
| 21.3.440 | 2026-12-11 | The La Suite numerique root installs cluster-lasuite 21.3.439 (lsn-operator v0.8.0), Artifact Hub changes updated |
| 21.3.467 | 2026-12-11 | The La Suite numerique root installs cluster-lasuite 21.3.467 (lsn-operator v0.8.1) |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.471 | 2026-12-12 | The root values-aoa-lasuite.yaml installs cluster-opensearch and cluster-lasuite 21.3.471 and labels the La Suite namespaces managed-by |
| 21.3.473 | 2026-12-13 | The root values-aoa-lasuite.yaml installs cluster-lasuite 21.3.473 (lsn-operator v0.10.0) |
| 21.3.474 | 2026-12-13 | The root values-aoa-lasuite.yaml installs cluster-lasuite 21.3.474 (Suite 2027.1.0-alpha.12) |
| 21.3.477 | 2026-12-15 | Enrol the La Suite platform and Suite namespaces for lsn-operator v0.11 with a guard of the root, and write one document separator per Application |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
| 21.3.502 | 2026-12-17 | Freeze each Application of the La Suite root whole; s3Endpoint is now a required variable |
