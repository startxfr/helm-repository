# ![cluster-kubecost](https://helm-repository.readthedocs.io/en/latest/img/cluster-kubecost.svg "Cluster Chart : Kubecost") Cluster Chart : Kubecost
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--kubecost-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+kubecost+startx)

This helm chart is used to deploy Kubecost handled by an operator to configure cluster cost observability and billing.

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
helm show chart startx/cluster-kubecost
```

### 4. Install this chart

```bash
helm install cluster-kubecost startx/cluster-kubecost
```

## Default values

Complete deployment of a Kubecost configuration with the following characteristics:

- Deploy the **kubecost-operator** Subscription in `default-kubecost`
- Deploy the **CostAnalyzer** CR instance in `default-kubecost`
- The `project` sub-chart creates the `default-kubecost` operator namespace

```bash
# base configuration running default configuration
helm install cluster-kubecost startx/cluster-kubecost
```

## Values files

- **startx** : Kubecost operator (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kubecost/values-startx.yaml))

```bash
helm install cluster-kubecost startx/cluster-kubecost -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kubecost/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-kubecost startx/cluster-kubecost -f <file>`) :

- [values-demo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kubecost/values-demo.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 8 keys, by top-level key: `project` (3), `kubecost` (2), `operator` (2), `context` (1)
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kubecost/values-startx_noinfra.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on `kubecost.spec`, `project.project.additionalLabels`, `project.project.additionalLabels.openshift.io/cluster-monitoring`

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `cluster-kubecost` using three dedicated ArgoCD Applications - one per concern - all sharing the same AppProject.
The kubecost operator installs in `default-kubecost`; the CostAnalyzer instance runs in `default-kubecost`:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-kubecost/examples/argocd/
oc apply -k .
```

The automated sync policy ensures ArgoCD reconciles each concern independently whenever the chart or values drift from the desired state.

## History

| Release  | Date       | Description                                    |
| -------- | ---------- | ---------------------------------------------- |
| 16.19.43 | 2025-02-27 | publish stable update for the full repository |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.15 | 2026-06-18 | Update kubecost and add argocd example |
| 21.3.17 | 2026-06-18 | Improve cluster-kubecost options |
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
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
