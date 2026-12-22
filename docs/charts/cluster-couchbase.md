# ![cluster-couchbase](https://helm-repository.readthedocs.io/en/latest/img/cluster-couchbase.svg "Cluster Chart : Couchbase") Cluster Chart : Couchbase
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--couchbase-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+couchbase+startx)

This helm chart is used to deploy Couchbase instances managed by a dedicated operator.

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
helm show chart startx/cluster-couchbase
```

### 4. Install this chart

```bash
helm install cluster-couchbase startx/cluster-couchbase
```

## Default values

Complete deployment of a project with the following characteristics :

- 1 **namespace:** named **default-couchbase** without constraints
- 1 **operator:** named **couchbase-enterprise-certified** configured with
  - The **stable** channel for community release
  - The **v2.8.0** version
  - Deployed under the **default-couchbase** project

```bash
# Create the project
helm install cluster-couchbase-project startx/cluster-couchbase --set project.enabled=true,operator.enabled=false,couchbase.enabled=false
# Deploy the couchbase operator
helm install cluster-couchbase-operator startx/cluster-couchbase --set project.enabled=false,operator.enabled=true,couchbase.enabled=false && sleep 10
# Configure default couchbase resources
helm install cluster-couchbase-instance startx/cluster-couchbase --set project.enabled=false,operator.enabled=false,couchbase.enabled=true
```

## Values files

- **startx** : Couchbase operator (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-startx.yaml))

```bash
helm install cluster-couchbase startx/cluster-couchbase -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-startx.yaml
```

### Other values files

The three planet files (`values-demo-jupiter.yaml`, `values-demo-mercury.yaml` and `values-demo-venus.yaml`) are not usable as they are: they need your passwords (see Procedures, Passwords). Values files without a detailed section above (each one is a complete set of values for `helm install cluster-couchbase startx/cluster-couchbase -f <file>`) :

- [values-demo-jupiter.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-demo-jupiter.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 45 keys, by top-level key: `operator` (18), `project` (13), `couchbaseConfig` (6), `clusterRbac` (3), ...
- [values-demo-mercury.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-demo-mercury.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 45 keys, by top-level key: `operator` (18), `project` (13), `couchbaseConfig` (6), `clusterRbac` (3), ...
- [values-demo-venus.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-demo-venus.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 45 keys, by top-level key: `operator` (18), `project` (13), `couchbaseConfig` (6), `clusterRbac` (3), ...
- [values-demo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-demo.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 12 keys, by top-level key: `project` (4), `operator` (3), `context` (2), `loader` (2), ...
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-couchbase/values-startx_noinfra.yaml) : context `startx/default/infra`; same values as `values-startx.yaml`

## Procedures

### Passwords: set your own

The chart sets no password. Set your own in your values, never in Git (a password in a values file is kept in the Helm release and in the
ArgoCD manifests):

- `cluster.list[].admin.password`: the administrator of the Couchbase cluster. Required when `admin.username` is set: the render fails
  without it, and the message names the key.
- `clusterRbac.users[].password`: the password of each Couchbase user. Required for every user: the render fails without it.
- `dockercfg.list[].password`: the password of the registry pull secret of the project values. The values files of this chart carry
  none now; this chart does not check it.

The planet values files need your passwords, and they must be given as a whole: Helm replaces a list when a second file sets it, so a file that holds only the passwords would replace the `cluster.list` and `clusterRbac.users` of the planet. Copy the planet file, keep the copy out of Git, and set the passwords in the copy, for example for `values-demo-venus.yaml`, which has two users:

```bash
cp values-demo-venus.yaml my-venus.yaml    # kept out of Git
# in my-venus.yaml: cluster.list[0].admin.password, clusterRbac.users[0].password and clusterRbac.users[1].password
helm install cluster-couchbase startx/cluster-couchbase -f my-venus.yaml
```

Keep the password values out of the command line and out of Git.

**Breaking for the installs that used the earlier demo values.** The earlier values files carried a published password for the
administrator and for the users, and registry credentials with a password in the values of `values-demo.yaml`,
`values-startx.yaml` and `values-startx_noinfra.yaml`. Those passwords are public, and they stay in the git history and in the
published packages. To rotate them:

1. choose one password per account: a password for the administrator, set in `cluster.list[].admin.password`, and a password for
   each user, set in that user's `clusterRbac.users[].password`. Keep them in a copy of the planet values file, outside Git;
2. change each password on the Couchbase cluster to the value of step 1, in the same maintenance window as the upgrade: in the
   Couchbase web console (Security, then Users), or through the REST API of the cluster (the users endpoint). Whether the Couchbase
   operator applies a changed Secret to a user that already exists is **not verified** here;
3. upgrade, then check that the Secrets `<name>-admin-auth` and `<name>-password` exist, and log in with the new password;
4. for the registry pull secret, change the password of the registry account, and set your own in `dockercfg.list[].password`.

This procedure has not been run on a cluster.

## Deploy with ArgoCD

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-couchbase/examples/argocd/
oc apply -k .
```

### Applications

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
| 21.3.12 | 2026-06-18 | Update couchbase-enterprise-certified operator to 2.9.2, add ArgoCD deployment examples |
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
| 21.3.507 | 2026-12-22 | BREAKING: no published password for the administrator and the users, a missing or empty one fails the render; the registry pull secret password is empty; rotate the demo passwords on the Couchbase cluster |
