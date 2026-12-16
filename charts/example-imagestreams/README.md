# ![example-imagestreams](https://helm-repository.readthedocs.io/en/latest/img/example-imagestreams.svg "Example Chart : ImageStreams") Example Chart : ImageStreams
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_example--imagestreams-E28A2B.svg)](https://artifacthub.io/packages/search?ts_query_web=example+imagestreams+startx)

This helm chart is used to used to load imagestreams into a given namespace.

This chart is part of the [example-xxx startx helm chart series](https://helm-repository.readthedocs.io#examples-helm-charts) focused on deploying various kind of application consuming the cluster services deployed using the [cluster-xxx charts](https://helm-repository.readthedocs.io#cluster-helm-charts).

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
helm show chart startx/example-imagestreams
```

### 4. Install this chart

```bash
helm install example-imagestreams startx/example-imagestreams
```

## Values files

### Default values file (values.yaml)

Simple imageStream deployment of a container image with the following characteristics :

- **1 imageStream** named **default** with **1 tag** :
  - **latest** representing container image **quay.io/startx/fedora:latest**

```bash
# base configuration running default configuration
helm install example-imagestreams startx/example-imagestreams
```

### STARTX values file (values-startx.yaml)

Imagestreams of startx public images hosted on quay.io and dockerhub. Theses stream are created into the **openshift** namespace.

- **1 imageStream** named **startx-os** based on **quay.io/startx/fedora** repository images. This imageStream contain **14 tags**
  - **fc26** representing container image **quay.io/startx/fedora:26**
  - **fc27** representing container image **quay.io/startx/fedora:27**
  - **fc28** representing container image **quay.io/startx/fedora:28**
  - **fc29** representing container image **quay.io/startx/fedora:29**
  - **fc30** representing container image **quay.io/startx/fedora:30**
  - **fc31** representing container image **quay.io/startx/fedora:31**
  - **fc32** representing container image **quay.io/startx/fedora:32**
  - **rawhide** representing container image **quay.io/startx/fedora:latest**
  - **ubi8** representing container image **quay.io/startx/ubi:8**
  - **centos8** representing container image **quay.io/startx/centos:8**
  - **centos7** representing container image **quay.io/startx/centos:7**
  - **centos6** representing container image **quay.io/startx/centos:6**
  - **alpine3** representing container image **quay.io/startx/alpine:3**
  - **latest** alias of the **rawhide** tag
- **1 imageStream** named **startx-apache** based on **quay.io/startx/apache** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-couchbase** based on **quay.io/startx/couchbase** with **12 tags** (fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6 and latest)
- **1 imageStream** named **startx-mariadb** based on **quay.io/startx/mariadb** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-memcache** based on **quay.io/startx/memcache** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-mongodb** based on **quay.io/startx/mongodb** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-nodejs** based on **quay.io/startx/nodejs** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-ooconv** based on **quay.io/startx/ooconv** with **11 tags** (fc27, fc28, fc29, fc30, fc31, fc32, rawhide, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-php** based on **quay.io/startx/php** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-postgresql** based on **quay.io/startx/postgresql** with **14 tags** (fc26, fc27, fc28, fc29, fc30, fc31, fc32, rawhide, ubi8, centos8, centos7, centos6, alpine3 and latest)
- **1 imageStream** named **startx-chrome** based on **quay.io/startx/chrome** with **7 tags** (fc30, fc31, fc32, rawhide, centos7, alpine3 and latest)
- **1 imageStream** named **startx-firefox** based on **quay.io/startx/firefox** with **7 tags** (fc30, fc31, fc32, rawhide, centos7, alpine3 and latest)

```bash
# configuration for the startx public images
helm install example-imagestreams-startx startx/example-imagestreams -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-sxapi/values-startx.yaml
```

### SXV4 values file (values-sxv4.yaml)

Imagestreams of container image used in the sxv4 project (depend on the sxtartx imagestreams examples previously exposed).

- **1 imageStream** named **sxv4-apache** with **3 tags** :
  - **dev** alias of the **startx-apache:latest** imagestream in **openshift** namespace
  - **test** alias of the **startx-apache:alpine3** imagestream in **openshift** namespace
  - **stable** alias of the **startx-apache:ubi8** imagestream in **openshift** namespace
- **1 imageStream** named **sxv4-mariadb** with **3 tags** :
  - **dev** alias of the **startx-mariadb:latest** imagestream in **openshift** namespace
  - **test** alias of the **startx-mariadb:alpine3** imagestream in **openshift** namespace
  - **stable** alias of the **startx-mariadb:ubi8** imagestream in **openshift** namespace
- **1 imageStream** named **sxv4-nodejs** with **3 tags** :
  - **dev** alias of the **startx-nodejs:latest** imagestream in **openshift** namespace
  - **test** alias of the **startx-nodejs:alpine3** imagestream in **openshift** namespace
  - **stable** alias of the **startx-nodejs:ubi8** imagestream in **openshift** namespace
- **1 imageStream** named **sxv4-php** with **3 tags** :
  - **dev** alias of the **startx-php:latest** imagestream in **openshift** namespace
  - **test** alias of the **startx-php:alpine3** imagestream in **openshift** namespace
  - **stable** alias of the **startx-php:ubi8** imagestream in **openshift** namespace

```bash
# configuration for the sxv4 project
helm install example-imagestreams-sxv4 startx/example-imagestreams -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-sxapi/values-sxv4.yaml
```

### Other values files

- **cdf-poc** : [values-cdf-poc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-cdf-poc.yaml)
- **demo** : [values-demo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-demo.yaml)
- **prgmk** : [values-prgmk.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-prgmk.yaml)
- **startx_noinfra** : [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-startx_noinfra.yaml)
- **sxcm** : [values-sxcm.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-sxcm.yaml)
helm install example-imagestreams startx/example-imagestreams -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-imagestreams/values-cdf-poc.yaml

## Values dictionary

### context values dictionary

| Key                 | Default   | Description                                                                       |
| ------------------- | --------- | --------------------------------------------------------------------------------- |
| context.scope       | default   | Name of the global scope for this application (organizational tenant)             |
| context.cluster     | localhost | Name of the cluster running this application (platform tenant)                   |
| context.environment | dev       | Name of the environment for this application (ex: dev, factory, preprod or prod) |
| context.component   | demo      | Component name of this application (logical tenant)                               |
| context.app         | example-imagestreams     | Application name (functional tenant, default use Chart name)                     |
| context.version     | 0.0.1     | Version name of this application (default use Chart appVersion)                   |

### chart values dictionary

| Key          | Default | Description                             |
| ------------ | ------- | --------------------------------------- |
| enabled      | false   | Enable the create of the images streams |
| imagestreams | []      | List of imagestreams (see next section) |

### imagestreams values dictionary

| Key         | Default       | Description                                 |
| ----------- | ------------- | ------------------------------------------- |
| name        | default       | Image stream name                           |
| enabled     | true          | enable the image stream                     |
| namespace   | openshift     | Namespace were imagestream must resid       |
| displayName | Default image | Display name of the image stream            |
| labels      | string        | Labels for the image stream                 |
| tags        | []            | List of imagestreamstags (see next section) |

### imagestreamstags values dictionary

| Key              | Default        | Description                                                   |
| ---------------- | -------------- | ------------------------------------------------------------- |
| name             | latest         | tag name                                                      |
| enabled          | true           | enable the image stream tag                                   |
| desc             | {}             | description of the image stream                               |
| desc.iconClass   | icon-openshift | icon class to use for this image and tags                     |
| desc.provider    | startx         | name of the provider                                          |
| desc.displayName | Default linux  | Display name of this tag                                      |
| desc.description | string         | desription of this tag                                        |
| desc.tags        | string         | list of tags for this IST                                     |
| desc.supports    | string         | supported service                                             |
| desc.sampleRepo  | url            | sample repository                                             |
| source           | {}             | source for this image stream tag                              |
| source.kind      | docker         | kind of source for this tag (is or docker, default is docker) |
| source.image     | string         | Image source (from repository or image streams) (mandatory)   |
| source.namespace | openshift      | Image source namespace (for kind is)                          |

## Deploy with ArgoCD

### Deploy via ArgoCD Application

`example-imagestreams` can be deployed by ArgoCD with a single `Application`. Adapt the destination namespace and the values to your
cluster.

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: example-imagestreams
  namespace: openshift-gitops
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable
    chart: example-imagestreams
    # pin an exact version in production (ADR-0004)
    targetRevision: 21.3.501
    helm:
      valueFiles:
        - values.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: default-imagestreams
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```


## History

| Release  | Date       | Description                                                                                    |
| -------- | ---------- | ---------------------------------------------------------------------------------------------- |
| 16.19.59 | 2024-12-09 | Align all chart to the 16.19.59 release |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.71 | 2025-11-27 | Align all charts to the same releas |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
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
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
