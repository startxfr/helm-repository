# ![cluster-nfd](https://helm-repository.readthedocs.io/en/latest/img/cluster-nfd.svg "Cluster Chart : NFD") Cluster Chart : NFD
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--nfd-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+nfd+startx)

This helm chart is used to deploy Node Feature Discovery handled by an operator for discovery of hardware profile and feature and Label nodes with a representation of theses features.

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
helm show chart startx/cluster-nfd
```

### 4. Install this chart

#### Default values

Complete deployment of a project with the following characteristics :

- 1 **project:** named **openshift-nfd** without constraints
- 1 **operator:** named **nfd** configured with
  - The **stable** channel for community release
  - The **4.11.0** version
  - Deployed under the **openshift-nfd** project
- 1 **NodeFeatureDiscovery:** named **nfd-instance** configured with default example config
- 1 **NodeFeatureRule:** named **my-sample-rule** configured with default example config

```bash
# Create the project
helm install cluster-nfd-project startx/cluster-nfd --set project.enabled=true,operator.enabled=false,nfd.enabled=false
# Deploy the OADP operator
helm install cluster-nfd-operator startx/cluster-nfd --set project.enabled=false,operator.enabled=true,nfd.enabled=false && sleep 10
# Configure default OADP resources
helm install cluster-nfd-instance startx/cluster-nfd --set project.enabled=false,operator.enabled=false,nfd.enabled=true,nfr.enabled=true
```

#### Other values files

- **startx** : NFD operator (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-startx.yaml))

```bash
helm install cluster-nfd startx/cluster-nfd -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-startx.yaml
```

## Values files

Example values files shipped with the chart, to use with `helm install -f <file>` :

- **mg** : against `values-startx.yaml`: differ on 4 keys, by top-level key: `project` (2), `nfd` (1), `operator` (1) (see [values-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-mg.yaml))
- **startx** : context `startx/default/infra`; against `values.yaml`: differ on 17 keys, by top-level key: `project` (6), `operator` (5), `context` (4), `nfd` (1), ... (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-startx.yaml))
- **startx_noinfra** : context `startx/default/infra`; against `values-startx.yaml`: differ on `operator.subscription.operator.config.infra` (true → false) (see [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-startx_noinfra.yaml))
- `examples/argocd/` : 5 example manifest(s) (see the ArgoCD or usage sections)

```bash
helm install cluster-nfd startx/cluster-nfd -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-nfd/values-mg.yaml
```

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `cluster-nfd` using three dedicated ArgoCD Applications - one per concern - all sharing the same AppProject:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-nfd/examples/argocd/
oc apply -k .
```

The automated sync policy ensures ArgoCD reconciles each concern independently whenever the chart or values drift from the desired state.

## History

| Release | Date       | Description                                       |
| ------- | ---------- | ------------------------------------------------- |
| 16.19.59 | 2024-12-09 | Align all chart to the 16.19.59 release |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.4 | 2026-06-17 | Improve cluster-nfd options |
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
