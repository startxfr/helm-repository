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
- **gitops** : [values-gitops.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-gitops.yaml), the generic gitops values (the Subscription and Application health checks)
- **startx-swm** : [values-startx-swm.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx-swm.yaml), the `values-startx.yaml` configuration for scope `startx`, environment `swm`

```bash
helm install cluster-argocd startx/cluster-argocd -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-startx.yaml
```

### App of apps values files

`values-aoa-infra-*.yaml` deploy a set of ArgoCD applications (one `app-infra-<chart>` application per chart) from one release:

- [values-aoa-infra-all.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-all.yaml) : 65 applications
- [values-aoa-infra-default.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-default.yaml) : 11 applications
- [values-aoa-infra-mgmt.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-mgmt.yaml) : 29 applications
- [values-aoa-infra-min.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-aoa-infra-min.yaml) : 7 applications

### La Suite numerique moved to chart suite

The root of La Suite numerique (the AppProject `lasuite`, its 15 Applications, and the health checks of the SuitePlatform and
the Suite) moved to chart `suite`: `charts/suite/values-aoa-lasuite.yaml` renders it with `root.enabled: true`, see the suite README,
section La Suite root. `values-aoa-lasuite.yaml` of this chart is a tombstone: it fails the render, so that a parent Application that
still points here does not render an empty root and prune its children. The tombstone refuses the render for the four reasons of the former La Suite guard, as `templates/lasuiteMoved.yaml` codes them: `lasuiteMoved` is set (whatever its value); an AppProject is named `lasuite`; an Application is named `lasuite-*` or has the project `lasuite`, with or without `vars`; `application.vars` holds a variable of the La Suite root (`platformNamespace`, `suiteNamespace`, `platformName`, `s3Endpoint`, `s3SecretName`, `cnpgSource`, `s3Region`, `bucketPrefix`), with or without an Application. `domain` and `argocdNamespace` are generic names: `application.vars` holding them alone is not refused, and neither are the other names of `application.vars`, which are the templated feature of every Application of this chart. Its `argocd_pins` are read by stable-keep and do not affect the refusal. `values-gitops.yaml` is the generic gitops values (the
Subscription and Application health checks); the health checks of the SuitePlatform and the Suite are in `charts/suite/examples/argocd-health.yaml`.

### Values files of the other charts

`values-app-*.yaml` (85 files, one `values-app-<chart>.yaml` for each of the 84 charts with `examples/argocd/`, plus the variant `values-app-cluster-quaysec.yaml`) hold the `argocd_project` and `application` lists of that chart. They are generated by `.tools/generate-values-app.py` from `examples/argocd/` of the chart. Use one as a value file of `cluster-argocd` to deploy the chart, for example [values-app-cluster-quay.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-argocd/values-app-cluster-quay.yaml). `values-app-cluster-quaysec.yaml` is the `cluster-quay` one with `values-startx_noinfra-secvuln.yaml` (security scanning) instead of `values-startx_noinfra-quay.yaml`.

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
this chart. **BREAKING:** a member of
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
project without one is left as it is).

**Every role is checked.** Argo CD writes the groups and policies of a role into its RBAC policy as CSV, and checks them only when
an AppProject is created or changed through its API; an AppProject applied by a sync is not checked. The chart checks them instead,
and the render fails on: a role name that is not letters, digits, `_` and `-`; a group that is not printable ASCII (Argo CD trims
Unicode spaces when it reads its CSV), holds a comma or a quote, starts or ends with a space, has more than 253 characters, holds a
wildcard (`* ? [ ]`), names every user or every ServiceAccount (`system:authenticated`, `system:unauthenticated`,
`system:serviceaccounts...`), or is another subject of the policy (`role:...`, `proj:...`, `edit`); a policy that is not
`p, proj:<project>:<role>, <resource>, <action>, <project>/<object>, allow|deny` for its own project and role, in printable ASCII
without a quote (a `g` line, another subject, or an object of another project); the action may carry a path
(`action/apps/Deployment/restart`, `update/*/Pod/*`). The AppProject `lasuite` is rendered by chart suite, not by this chart.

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
    - name: nfd
      source:
        chart: cluster-nfd
        rev: 21.3.1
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
| 21.3.513 | 2026-12-28 | BREAKING: the AppProject admin role goes to system:cluster-admins only and every role is checked; the La Suite root moves to chart suite; customer-specific values files are removed |
