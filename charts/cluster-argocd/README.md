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
  The parameters are `application.vars`: `domain`, `platformNamespace`, `suiteNamespace`, `platformName`, `s3SecretName`, `cnpgSource`, plus the optional `s3Endpoint`, `s3Region`, `bucketPrefix` and `argocdNamespace` (the defaults are neutral placeholders). The three namespaces the root creates (`opensearch-operator`, the platform and the Suite namespaces) carry the label `argocd.argoproj.io/managed-by: <argocdNamespace>` (default `openshift-gitops`), so that the GitOps operator grants the Argo CD instance its rights there.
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
| 10   | `lasuite-rhbk-project`             | `cluster-rhbk`         | `platformNamespace`    | `project` (no finalizer, label `lasuite.startx.fr/platform`)  |
| 11   | `lasuite-rhbk-operator`            | `cluster-rhbk`         | `platformNamespace`    | `operator` (the `OperatorGroup` targets the platform namespace) |
| 12   | `lasuite-opensearch-bindings-app`  | `cluster-opensearch`   | `platformNamespace`    | `serviceAccountBindings` (ServiceAccount, Role, RoleBinding)  |
| 15   | `lasuite-platform-app`             | `cluster-lasuite`      | `platformNamespace`    | `suitePlatform`                                               |
| 20   | `lasuite-suite-project`            | `cluster-lasuite`      | `suiteNamespace`       | `project` (no finalizer)                                      |
| 30   | `lasuite-suite-app`                | `cluster-lasuite`      | `suiteNamespace`       | `suite`                                                       |

The S3 Secret named by `s3SecretName` is created outside Git, in `suiteNamespace`. The two namespaces may already exist (the `-project` Applications adopt them, carry `Prune=false` and have no finalizer, so deleting
an Application never deletes a namespace). The `lasuite.startx.fr/platform` label of the platform namespace is set by the `lasuite-rhbk-project` Application with the value of `platformName`: the operator writes the same label, a different value makes the platform report a conflict.
Deletion is the reverse order: `lasuite-suite-app`, `lasuite-platform-app`, then the operators.
`values-app-cluster-opensearch.yaml` and `values-app-cluster-lasuite.yaml` are the usual generated files of the two charts (see below); they are not part of the root.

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
(`--set application.vars.domain=example.org`, or an ArgoCD Application parameter) and reach every Application.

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
