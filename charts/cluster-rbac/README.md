# ![cluster-rbac](https://helm-repository.readthedocs.io/en/latest/img/cluster-rbac.svg "Cluster Chart : RBAC") Cluster Chart : RBAC
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--rbac-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+rbac+startx)

This helm chart is used to create a RBAC cluster configuration with group and user required as a default config fo the targeted cluster.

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
helm show chart startx/cluster-rbac
```

### 4. Install this chart

```bash
helm install cluster-rbac startx/cluster-rbac
```

## Default values

Complete deployment of a project with the following characteristics :

- 1 **group** named **mygroup_example** with the **basic-user** cluster role
- 1 **clusterRole** named **mygroup_example-basic-user** who gave the **basic-user** cluster role to all members of the **mygroup_example** group

```bash
# base configuration running default configuration
helm install cluster-rbac startx/cluster-rbac
```

## Values files

- **startx** : Startx RBAC default context with dev, devops, ops and admin groups (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-startx.yaml))

```bash
helm install cluster-rbac startx/cluster-rbac -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-rbac startx/cluster-rbac -f <file>`) :

- [values-cdf-poc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-cdf-poc.yaml) : against `values-startx.yaml`: differ on 4 keys, by top-level key: `context` (3), `roles` (1)
- [values-prgmk.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-prgmk.yaml) : against `values-startx.yaml`: differ on `context.app` (startx-rbac → pragmatik-rbac), `context.scope` (startx → pragmatik), `roles.list`
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-startx_noinfra.yaml) : context `startx/default/infra`; same values as `values-startx.yaml`
- [values-ubisoft.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-rbac/values-ubisoft.yaml) : against `values-startx.yaml`: differ on `groups.list`, `roles.list`

## Values dictionary

### context

| Key                   | Default       | Description                                                       |
| --------------------- | ------------- | ----------------------------------------------------------------- |
| `context.scope`       | `myscope`     | Name of the global scope for this application (organizational tenant) |
| `context.cluster`     | `default`     | Name of the cluster running this application (platform tenant)    |
| `context.environment` | `myenv`       | Name of the environment (dev, factory, preprod or prod)           |
| `context.component`   | `mycomponent` | Component name of this application (logical tenant)               |
| `context.app`         | `startx-rbac` | Application name (functional tenant)                              |
| `context.version`     | `4.18.11`     | Version name of this application                                  |

### groups

| Key                         | Default | Description |
| --------------------------- | ------- | ----------- |
| `groups.enabled`            | `false` | Create the groups of the list and their bindings |
| `groups.list[].id`          |         | Identifier of the entry, used in the names of the generated objects (`<id>-<role>`) |
| `groups.list[].name`        |         | Name of the OpenShift group |
| `groups.list[].users`       |         | Users of the group, when the chart creates it |
| `groups.list[].enableGroup` | `true`  | Create the `Group` object. Set it to `false` for a group created by the OAuth server from the groups claim of an identity provider, or by an LDAP sync |
| `groups.list[].role`        |         | Cluster role granted to the group |
| `groups.list[].enableCRB`   | `true`  | Create a `ClusterRoleBinding`: the role applies to the whole cluster. Never created when `namespaces` is set |
| `groups.list[].namespaces`  |         | Namespaces where the role is granted, with one `RoleBinding` named `<id>-<role>` in each of them. The role then applies to these namespaces only. Cannot be combined with `enableCRB: true` |

Example: a group created by the OAuth server from the groups claim, editor in two namespaces only.

```yaml
groups:
  enabled: true
  list:
    - id: myteam-edit
      name: myteam
      enableGroup: false
      role: edit
      namespaces:
        - myproject-dev
        - myproject-prod
```

### roles

| Key                      | Default   | Description |
| ------------------------ | --------- | ----------- |
| `roles.enabled`          | `false`   | Create the roles of the list |
| `roles.list[].id`        |           | Identifier of the role |
| `roles.list[].name`      |           | Name of the role |
| `roles.list[].scope`     | `local`   | `cluster` or `global` creates a `ClusterRole`, any other value a `Role` |
| `roles.list[].namespace` | `default` | Namespace of the `Role` |
| `roles.list[].rules`     |           | RBAC rules of the role, as a YAML string |

## Deploy with ArgoCD

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-rbac/examples/argocd/
oc apply -k .
```

### Applications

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
| 21.3.12 | 2026-06-19 | Add ArgoCD deployment examples |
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
| 21.3.421 | 2026-12-01 | publish stable update for the full repository |
| 21.3.427 | 2026-12-02 | publish stable update for the full repository |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
