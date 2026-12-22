# ![example-catalog](https://helm-repository.readthedocs.io/en/latest/img/example-catalog.svg "Example Chart : Catalog") Example Chart : catalog
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_example--catalog-E28A2B.svg)](https://artifacthub.io/packages/search?ts_query_web=example+catalog+startx)

This helm chart is chart used to deploy various example of application used in Startx demo and mostly based on [sxapi helm chart](https://helm-repository.readthedocs.io/en/latest/charts/sxapi) microservice framework.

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
helm show chart startx/example-catalog
```

### 4. Install this chart

```bash
helm install example-catalog startx/example-catalog
```

## Values files

### Default values file (values.yaml)

Complete deployment of an sxapi application with the following characteristics :

- 1 **service** named **example-catalog** load balancing to pod deployed
- 1 **deployment** named **example-catalog** deploying **1 pod** from version **0.3.63** sxapi image running the **prod:start** command with debug disabled
- 2 **configMap** holding sxapi configuration and pod environment variable context

```bash
# base configuration running default configuration
helm install example-catalog startx/example-catalog
```

### Development values file (values-dev.yaml)

Complete deployment of a sxapi development application with the following characteristics :

- 1 **service** named **example-catalog-dev** load balancing to pod deployed
- 1 **deployment** named **example-catalog-dev** deploying **1 pod** from version **0.3.63** sxapi image running the **dev:start** command with debug disabled
- 2 **configMap** holding sxapi configuration and pod environment variable context

```bash
# base configuration running tekton v1.0.1 configuration
helm install example-catalog startx/example-catalog -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-dev.yaml
```

### Other values files

- **aap** : [values-aap.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-aap.yaml)
- **affinity** : [values-affinity.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-affinity.yaml)
- **costs** : [values-costs.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-costs.yaml)
- **elasticsearch** : [values-elasticsearch.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-elasticsearch.yaml)
- **hugo** : [values-hugo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-hugo.yaml)
- **istio-mg** : [values-istio-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-istio-mg.yaml)
- **istio** : [values-istio.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-istio.yaml)
- **keycloak** : [values-keycloak.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-keycloak.yaml), which needs the admin password on the command line: `--set demo.keycloak.adminPassword=…` (the password ends up in the Helm release and in the realm resource)
helm install example-catalog startx/example-catalog -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-aap.yaml

- [values-kubevirt.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-kubevirt.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-priority.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-priority.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-s2i.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-s2i.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_block-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_block-mg.yaml) : against `values.yaml`: differ on 155 keys, by top-level key: `demo` (145), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_block.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_block.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 155 keys, by top-level key: `demo` (145), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_context.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_context.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_fs.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_fs.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_obj.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_obj.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 158 keys, by top-level key: `demo` (148), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_odf_apps.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_odf_apps.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-storage_odf_context.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-storage_odf_context.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 157 keys, by top-level key: `demo` (147), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-sxapi_build.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-sxapi_build.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-sxapi_knative.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-sxapi_knative.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 155 keys, by top-level key: `demo` (145), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-taintoleration.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-taintoleration.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-tekton-pipelines.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-tekton-pipelines.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 163 keys, by top-level key: `demo` (153), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-vault.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-vault.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 155 keys, by top-level key: `demo` (145), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...
- [values-yaml.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/example-catalog/values-yaml.yaml) : context `startx/default/dev`; against `values.yaml`: differ on 154 keys, by top-level key: `demo` (144), `context` (5), `demoAnsibleController` (1), `demoAnsibleProject` (1), ...

## Values dictionary

### context values dictionary

| Key                 | Default   | Description                                                                       |
| ------------------- | --------- | --------------------------------------------------------------------------------- |
| context.scope       | default   | Name of the global scope for this application (organizational tenant)             |
| context.cluster     | localhost | Name of the cluster running this application (platform tenant)                   |
| context.environment | dev       | Name of the environment for this application (ex: dev, factory, preprod or prod) |
| context.component   | demo      | Component name of this application (logical tenant)                               |
| context.app         | example-catalog     | Application name (functional tenant, default use Chart name)                     |
| context.version     | 0.0.1     | Version name of this application (default use Chart appVersion)                   |

### example-catalog values dictionary

| Key                   | Default    | Description                                           |
| --------------------- | ---------- | ----------------------------------------------------- |
| sxapi.service.enabled | false      | Enable service for this application                   |
| sxapi.version         | 0.3.63     | Sxapi image version to run                            |
| sxapi.profile         | prod:start | Profile to run inside the container                   |
| sxapi.debug           | true       | Enable debuging of the container                      |
| sxapi.replicas        | 1          | Define the number of replicas for this sxapi instance |
| sxapi.data            | string     | Files to load into the application                    |

## Elasticsearch demo

The `demo.elasticsearch` demo (`values-elasticsearch.yaml`) renders an `Elasticsearch` resource named `demo`. The OpenShift
Elasticsearch operator reads the certificates and keys of the cluster from a Secret of the same name (`demo`) in the
namespace of the demo (`demo-elasticsearch` by default). **The chart no longer renders that Secret** : it used to ship a
certificate authority, three certificates and their private keys, now public in the git history and in the published
packages (the three leaf certificates expired in September 2023 and the certificate authority in September 2026). Do not reuse those keys. This is breaking for a cluster installed
with a previous version : an upgrade, or an ArgoCD sync with prune, deletes the old `demo` Secret ; create the new one apart,
with your own authority, in the namespace of the demo and before the `Elasticsearch` resource starts :

```bash
umask 077 ; cd "$(mktemp -d)"
ns=demo-elasticsearch
openssl req -x509 -newkey rsa:4096 -nodes -keyout ca.key -out admin-ca -days 365 -subj "/CN=openshift-cluster-logging-signer"
cat > san.cnf <<EOF
subjectAltName = IP:127.0.0.1, IP:::1, DNS:localhost, DNS:elasticsearch, DNS:elasticsearch.${ns}.svc, DNS:elasticsearch-cluster, DNS:elasticsearch-cluster.${ns}.svc
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth, clientAuth
EOF
for cn in system.admin elasticsearch logging-es; do
  openssl req -new -newkey rsa:4096 -nodes -keyout $cn.key -out $cn.csr -subj "/O=Logging/OU=OpenShift/CN=$cn"
  openssl x509 -req -in $cn.csr -CA admin-ca -CAkey ca.key -CAcreateserial -days 365 -extfile san.cnf -out $cn.crt
done
oc create secret generic demo -n $ns --from-file=admin-ca \
  --from-file=admin-cert=system.admin.crt --from-file=admin-key=system.admin.key \
  --from-file=elasticsearch.crt --from-file=elasticsearch.key \
  --from-file=logging-es.crt --from-file=logging-es.key

# the Secret holds the keys now : delete the *.key files, and keep ca.key in your own secret store (or delete it)
```

The names and the subjects (`O=Logging, OU=OpenShift, CN=system.admin`, `elasticsearch`, `logging-es`) are those of the
certificates the chart used to ship ; the `openssl` commands were run to check that they produce them, the result was not
tried against the operator.

## Procedures

### Demo VMs and Keycloak credentials

The demo VMs (`demo.kubevirt`) and the demo Keycloak realm (`demo.keycloak`) set no password and no SSH key. The cloud-config of a
VM creates no user unless you set one: with `demo.kubevirt.cloudInit.users` empty, no key gives a login. A minimal working VM, with a
named user and your own key, is:

```yaml
demo:
  kubevirt:
    cloudInit:
      users:
        - name: demo
          sudo: ALL=(ALL) NOPASSWD:ALL
          lock_passwd: true
          ssh_authorized_keys:
            - ssh-ed25519 AAAA...your-own-public-key... you@example.org
```

`demo.kubevirt.cloudInit.sshAuthorizedKeys` is rendered as the top-level `ssh_authorized_keys` of the cloud-config: it applies to the
default user only, which exists only when `users` contains `default`. Prefer the user block above. The underscore spelling is the
documented one; the hyphen spelling of the earlier cloud-config is the legacy one.

- `demo.keycloak.adminPassword`: the password of the demo admin user. It is required when `demo.keycloak` is enabled: the render fails
  without it, and the message names the key. The password ends up in the Helm release and in the realm resource, so give it on the
  command line (`--set demo.keycloak.adminPassword=…`) or in a private values file kept out of Git.

**Breaking for the installs that used the earlier demo values.** The earlier values carried a published password hash and its clear
password in a comment, the maintainer's SSH key with `sudo: ALL=(ALL) NOPASSWD:ALL`, and a Keycloak admin with a published password. The
earlier cloud-config did not parse as YAML (its `users` block sat at the indent of the key item), so cloud-init most probably never
created the demo user or installed the key. If the user was created (not verified), check the VM, and remove the user and its key. This
patch fixes the indent as well. The demo users keep `emailVerified` with no email address, which is harmless. This procedure has not been
run on a cluster.

## Deploy with ArgoCD

### Deploy via ArgoCD Application

`example-catalog` can be deployed by ArgoCD with a single `Application`. Adapt the destination namespace and the values to your
cluster.

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: example-catalog
  namespace: openshift-gitops
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable
    chart: example-catalog
    # pin an exact version in production (ADR-0004)
    targetRevision: 21.3.505
    helm:
      valueFiles:
        - values.yaml
  destination:
    server: https://kubernetes.default.svc
    namespace: default-catalog
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

## History

| Release  | Date       | Description                                                                                       |
| -------- | ---------- | ------------------------------------------------------------------------------------------------- |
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
| 21.3.361 | 2026-11-10 | Fix dependency version pins |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support |
| 21.3.373 | 2026-11-19 | align inter-chart dependency pins |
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
| 21.3.476 | 2026-12-13 | BREAKING for the Elasticsearch demo: stop shipping the demo certificate authority and private keys, create the demo Secret apart |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
| 21.3.505 | 2026-12-22 | BREAKING for the kubevirt and keycloak demos: no published VM password, SSH key or Keycloak password, and no personal e-mail; demo.keycloak.adminPassword is required when demo.keycloak is enabled |
