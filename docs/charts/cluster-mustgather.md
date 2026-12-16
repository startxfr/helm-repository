# ![cluster-mustgather](https://helm-repository.readthedocs.io/en/latest/img/cluster-mustgather.svg "Cluster Chart : MustGather") Cluster Chart : MustGather
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--mustgather-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+mustgather+startx)

This helm chart is used to configure MustGather at the cluster level and help you manage attaching this MustGather to an existing case from the redhat support.


This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

- The operator is the community **must-gather-operator** 1.1.2 (package `must-gather-operator`, channel `alpha`, catalog `community-operators`). It supports the `AllNamespaces` mode only: its `Subscription` goes into `openshift-operators`, which already has a global `OperatorGroup`.
- A report (`MustGather`, API `redhatcop.redhat.io/v1alpha1`) runs in its own namespace (`report.namespace`, default `default-mustgather`) with a ServiceAccount (`report.serviceAccount`) and reads the Red Hat support credentials from a Secret (`report.rhnCreds`) **in that same namespace**. The Secret has two keys, `username` and `password`.
  Create it yourself (the usual way: the password does not belong in Git), or let the chart create it with `redhatCreds.enabled: true` and real values passed from a values file kept out of Git.
- The ServiceAccount (`mustgather-admin`) is rendered by the `project` dependency (`project.enabled: true`) in `project.project.name`, which is `default-mustgather` as the namespace of the report. Its **cluster-admin** right is a **ClusterRoleBinding** named `startx-mustgather-admin` (`project.rbac.sa[].type: cluster`, no namespace): a report gathers cluster resources, which a `RoleBinding` in `default-mustgather` would not allow.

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
helm show chart startx/cluster-mustgather
```

### 4. Install this chart

```bash
helm install cluster-mustgather startx/cluster-mustgather
```

## Default values

Complete deployment of a MustGather configuration with the following characteristics:

- 1 **operator** subscription named **must-gather-operator** in **openshift-operators** (no `OperatorGroup`: the global one is used, the operator works in `AllNamespaces` mode only)
- Nothing else: the **MustGather** report (`report.enabled`), the Secret with the Red Hat credentials (`redhatCreds.enabled`) and the ServiceAccount of the report with its cluster-wide `cluster-admin` ClusterRoleBinding `startx-mustgather-admin` (`project.enabled`) are off
- A report is named `startx-mustgather-<caseID>` (plus `-<report.suffix>` when set), the same name at every render. The operator 1.1.2 has no `audit` option, the chart does not render it

```bash
# base configuration running default configuration
helm install cluster-mustgather startx/cluster-mustgather
```

## Values files

- **startx** : mustgather cluster wide service configuration using mustgather operator; with `project.enabled: true` the ServiceAccount `mustgather-admin` is bound to `cluster-admin` by the ClusterRoleBinding `startx-mustgather-admin` (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-mustgather/values-startx.yaml))

```bash
helm install cluster-mustgather startx/cluster-mustgather -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-mustgather/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-mustgather startx/cluster-mustgather -f <file>`) :

- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-mustgather/values-startx_noinfra.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on `operator.subscription.operator.config.infra` (true → false)

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `cluster-mustgather` using two dedicated ArgoCD Applications sharing the same AppProject: `cluster-mustgather-operator` (wave 5, the subscription) and `cluster-mustgather-app` (wave 10, the ServiceAccount of the report, its cluster-wide `cluster-admin` ClusterRoleBinding `startx-mustgather-admin` and the `MustGather`, which ignores the finalizers the operator adds: `ignoreDifferences` on `redhatcop.redhat.io` `MustGather`).
The Secret with the Red Hat credentials is not part of the examples: create it in `default-mustgather` before the sync of `cluster-mustgather-app` (keys `username` and `password`, name `startx-rhsupport-creds` with `values-startx_noinfra.yaml`).
The must-gather operator installs in `openshift-operators` (AllNamespaces); MustGather report instances run in `default-mustgather`:

> The must-gather operator requires AllNamespaces scope to trigger must-gather on any namespace. No dedicated operator namespace is created — the subscription goes into `openshift-operators`.

```bash
git clone https://github.com/startxfr/helm-repository.git
cd helm-repository/charts/cluster-mustgather/examples/argocd/
oc apply -k .
```

The automated sync policy ensures ArgoCD reconciles each concern independently whenever the chart or values drift from the desired state.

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
| 21.3.4 | 2026-06-17 | Improve cluster-mustgather options |
| 21.3.278 | 2026-08-14 | add centigpu |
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
| 21.3.430 | 2026-12-10 | ArgoCD example ignores the real MustGather group, no placeholder credentials by default, deterministic report name, no audit field |
| 21.3.439 | 2026-12-10 | Bind the report ServiceAccount to cluster-admin with a ClusterRoleBinding |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
