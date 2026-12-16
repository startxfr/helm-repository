# ![operator](https://helm-repository.readthedocs.io/en/latest/img/operator.svg "Basic Chart : Operator") Basic Chart : Operator
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_operator-83E22B.svg)](https://artifacthub.io/packages/search?ts_query_web=operator+startx)

This helm chart is used to configure various operator using subscription (openshift) or CRD (k8s) resources.

This chart is part of the [basic-xxx startx helm chart series](https://helm-repository.readthedocs.io#basic-helm-charts) used by [cluster-xxx charts](https://helm-repository.readthedocs.io#cluster-helm-charts) and [example-xxx charts](https://helm-repository.readthedocs.io#examples-helm-charts).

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
helm show chart startx/operator
```

### 4. Install this chart

```bash
helm install operator startx/operator
```

## Values files

### Default values file (values.yaml)

Complete deployment of an operator with the following characteristics :

- 1 **subscription** named **codeready-workspaces** in namespace **openshift-workspaces**
  - operator named **codeready-workspaces**
  - version **2.3.0** of **crwoperator** CSV
  - source is **redhat-operators** from **openshift-marketplace** namespace
- 1 **operatorGroup** named **codeready-workspaces** in namespace **openshift-workspaces**

```bash
# base configuration running default configuration
helm install operator-workspaces startx/operator
```

### Tekton v1.0.1 values file (values-tekton-1.0.1.yaml)

Complete deployment of a tekton v1.0.1 operator with the following characteristics :

- 1 **subscription** named **openshift-pipelines-operator-rh** in namespace **openshift-workspaces**
  - operator named **openshift-pipelines-operator-rh**
  - version **1.0.1** of **openshift-pipelines-operator** CSV
  - source is **redhat-operators** from **openshift-marketplace** namespace

```bash
# base configuration running tekton v1.0.1 configuration
helm install operator-pipelines startx/operator -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-tekton-1.0.1.yaml
```

### CRW v2.3.0 values file (values-crw-2.3.0.yaml)

Complete deployment of a CRW v2.3.0 operator with the following characteristics :

- 1 **subscription** named **codeready-workspaces** in namespace **openshift-workspaces**
  - operator named **codeready-workspaces**
  - version **2.3.0** of **crwoperator** CSV
  - source is **redhat-operators** from **openshift-marketplace** namespace
- 1 **operatorGroup** named **codeready-workspaces** in namespace **openshift-workspaces**

```bash
# base configuration running CRW v2.3.0 configuration
helm install operator-workspaces startx/operator -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crw-2.3.0.yaml
```

### 3scale v0.6.0 values file (values-3scale-0.6.0.yaml)

Complete deployment of a 3scale v0.6.0 operator with the following characteristics :

- 1 **subscription** named **3scale-operator** in namespace **startx-3scale**
  - operator named **3scale-operator**
  - version **0.6.0** of **3scale-operator** CSV
  - source is **redhat-operators** from **openshift-marketplace** namespace
- 1 **operatorGroup** named **3scale-operator** in namespace **startx-3scale**

```bash
# base configuration running 3scale v0.6.0 configuration
helm install operator-3scale startx/operator -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-3scale-0.6.0.yaml
```

### Other values files

- **3scale-0.12.13** : [values-3scale-0.12.13.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-3scale-0.12.13.yaml)
- **couchbase-1.2.2** : [values-couchbase-1.2.2.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-couchbase-1.2.2.yaml)
- **couchbase-2.1.0** : [values-couchbase-2.1.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-couchbase-2.1.0.yaml)
- **couchbase-2.8.0** : [values-couchbase-2.8.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-couchbase-2.8.0.yaml)
- **crunchy-5.2.0** : [values-crunchy-5.2.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crunchy-5.2.0.yaml)
- **crunchy-5.8.1** : [values-crunchy-5.8.1.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crunchy-5.8.1.yaml)
- **crw-2.11.0** : [values-crw-2.11.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crw-2.11.0.yaml)
helm install operator startx/operator -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-3scale-0.12.13.yaml

- [values-crw-2.12.101.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crw-2.12.101.yaml) : context `startx/default/infra`; against `values.yaml`: differ on 14 keys, by top-level key: `context` (5), `subscription` (4), `consolePlugin` (3), `operatorGroup` (2)
- [values-crw-2.13.100.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crw-2.13.100.yaml) : context `startx/default/infra`; against `values.yaml`: differ on 15 keys, by top-level key: `context` (5), `subscription` (4), `consolePlugin` (3), `operatorGroup` (3)
- [values-crw-3.7.2.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-crw-3.7.2.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 16 keys, by top-level key: `context` (5), `subscription` (5), `consolePlugin` (3), `operatorGroup` (3)
- [values-devspaces-3.1.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-devspaces-3.1.0.yaml) : context `startx/default/infra`; against `values.yaml`: differ on 17 keys, by top-level key: `context` (5), `subscription` (5), `operatorGroup` (4), `consolePlugin` (3)
- [values-devspaces-3.4.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-devspaces-3.4.0.yaml) : context `startx/default/infra`; against `values.yaml`: differ on 17 keys, by top-level key: `context` (5), `subscription` (5), `operatorGroup` (4), `consolePlugin` (3)
- [values-devworkspaces-0.33.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-devworkspaces-0.33.0.yaml) : context `startx/default/infra`; against `values.yaml`: differ on 19 keys, by top-level key: `subscription` (8), `context` (5), `consolePlugin` (3), `operatorGroup` (3)
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-startx_noinfra.yaml) : context `startx/default/demo`; against `values.yaml`: differ on 14 keys, by top-level key: `context` (4), `operatorGroup` (4), `subscription` (4), `consolePlugin` (2)
- [values-tekton-1.13.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-tekton-1.13.0.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 19 keys, by top-level key: `subscription` (6), `context` (5), `operatorGroup` (5), `consolePlugin` (3)
- [values-tekton-1.18.0.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-tekton-1.18.0.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 18 keys, by top-level key: `subscription` (6), `context` (5), `operatorGroup` (4), `consolePlugin` (3)
- [values-tekton-1.8.2.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/operator/values-tekton-1.8.2.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 19 keys, by top-level key: `subscription` (6), `context` (5), `operatorGroup` (5), `consolePlugin` (3)

## Values dictionary

### context values dictionary

| Key                 | Default   | Description                                                                       |
| ------------------- | --------- | --------------------------------------------------------------------------------- |
| context.scope       | default   | Name of the global scope for this application (organizational tenant)             |
| context.cluster     | localhost | Name of the cluster running this application (platform tenant)                   |
| context.environment | dev       | Name of the environment for this application (ex: dev, factory, preprod or prod) |
| context.component   | demo      | Component name of this application (logical tenant)                               |
| context.app         | operator  | Application name (functional tenant, default use Chart name)                     |
| context.version     | 0.0.1     | Version name of this application (default use Chart appVersion)                   |

### operator values dictionary

| Key                                    | Default               | Description                                                                 |
| -------------------------------------- | --------------------- | --------------------------------------------------------------------------- |
| subscription.enabled                   | true                  | Enable deployment of the subscription                                       |
| subscription.name                      | default               | name of the subscription (mandatory)                                        |
| subscription.namespace                 | default               | namespace of the subscription                                               |
| subscription.version                   | v0.1.0                | version of the operator to deploy (mandatory)                               |
| subscription.operator                  | object                | Configuration of the CRW operator                                           |
| subscription.operator.channel          | latest                | The CRW channel to use                                                      |
| subscription.operator.name             | default               | name of the operator (if not set, use the subscription name)                |
| subscription.operator.csv              | default               | name of the CSV (if not set, use the subscription name)                     |
| subscription.operator.source.name      | redhat-operators      | name of the operator source                                                 |
| subscription.operator.source.namespace | openshift-marketplace | Namespace of the operator source                                            |
| operatorGroup.enabled                  | true                  | Enable deployment of an operatorGroup for the subscription                  |
| operatorGroup.name                     | default               | name of the operatorGroup (if not set, use the subscription name)           |
| operatorGroup.namespace                | default               | namespace of the operatorGroup (if not set, use the subscription namespace) |
| operatorGroup.providedAPIs             | default.local         | ist of the provided APIs (mandatory if enabled)                             |

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `operator` using a single ArgoCD Application sharing a dedicated AppProject.
The chart creates operator subscriptions and operator groups in the target namespace:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/operator/examples/argocd/
oc apply -k .
```

The automated sync policy ensures ArgoCD reconciles the operator subscription whenever the chart or values drift from the desired state.

## History

| Release  | Date       | Description                                                                                                                   |
| -------- | ---------- | ----------------------------------------------------------------------------------------------------------------------------- |
| 16.19.43 | 2025-02-27 | publish stable update for the full repository |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.21 | 2026-06-19 | release basic version |
| 21.3.70 | 2026-06-20 | Improve doc and argocd examples |
| 21.3.222 | 2026-08-08 | Improve operator options |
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
| 21.3.410 | 2026-11-22 | full repository release: README conventions (Values files, Deploy with ArgoCD), conventions page |
| 21.3.412 | 2026-11-22 | full repository release: internal pins on the previous published version (ADR-0006) |
| 21.3.416 | 2026-11-23 | stable update: chart fixes (project, cluster-mongo, cluster-oadp, cluster-pipeline, cluster-machine, example-catalog); cluster-dvo accepts the grafana keys next to its historical keys, which keep priority |
| 21.3.418 | 2026-11-23 | commit a stable release of all charts |
| 21.3.429 | 2026-12-10 | the catalog source name accepts any DNS-1123 name, so a chart can subscribe from its own CatalogSource |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
