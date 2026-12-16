# ![cluster-externalsecrets](https://helm-repository.readthedocs.io/en/latest/img/cluster-externalsecrets.svg "Cluster Chart : External Secrets") Cluster Chart : External Secrets
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--externalsecrets-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+externalsecrets+startx)

This helm chart is used to deploy the External Secrets Operator for Red Hat OpenShift. It installs the operator, the
`ExternalSecretsConfig` that makes it deploy External Secrets, and a list of `ClusterSecretStore` objects for any
provider supported by External Secrets (HashiCorp Vault, cloud secret managers...).

To read a Bitwarden or Vaultwarden vault, deploy the bridge of the
[cluster-bitwarden](https://helm-repository.readthedocs.io/en/latest/charts/cluster-bitwarden) chart next to this one
(see [Bitwarden or Vaultwarden vault](#bitwarden-or-vaultwarden-vault)).

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

| Requirement | Detail |
| --- | --- |
| OpenShift | Tested on OpenShift 4.22 (FIPS). See the [Red Hat documentation of the External Secrets Operator for Red Hat OpenShift](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/external-secrets-operator-for-red-hat-openshift) for the supported versions. The `kubeVersion` of the chart requires Kubernetes 1.30 or later |
| External Secrets Operator for Red Hat OpenShift 1.2 | `redhat-operators` catalog, package `openshift-external-secrets-operator`, channel `stable-v1.2`. Installed by the `operator` sub-chart in the `external-secrets-operator` namespace, for all namespaces (the only install mode it supports). The operator deploys External Secrets in the `external-secrets` namespace |
| API versions | `operator.openshift.io/v1alpha1` for the `ExternalSecretsConfig`, `external-secrets.io/v1` for the stores |
| Network policies | Without `controllerConfig.networkPolicies` in the `ExternalSecretsConfig`, the operator isolates the External Secrets pods with deny-all policies and no store can reach its provider. The default spec of the chart allows any egress of the core controller, to be restricted to the providers in use (see below) |
| FIPS | The operator CSV declares `features.operators.openshift.io/fips-compliant: "true"` |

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
helm show chart startx/cluster-externalsecrets
```

### 4. Install this chart

```bash
helm install cluster-externalsecrets startx/cluster-externalsecrets
```

## Default values

Complete deployment of a project with the following characteristics, using the `values-startx.yaml` values :

- 1 **namespace:** named **external-secrets-operator** without constraints
- 1 **operator:** named **openshift-external-secrets-operator** configured with
  - The **stable-v1.2** channel of the redhat catalog, manual install plan approval
  - The **v1.2.1** version
  - Deployed under the **external-secrets-operator** project for all namespaces, on infra nodes
- 1 **externalsecretsconfig:** named **cluster**, External Secrets deployed in the **external-secrets** namespace, any
  egress allowed for the core controller
- no **clustersecretstore** (empty list)

```bash
# Create the project
helm install cluster-externalsecrets-project startx/cluster-externalsecrets -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml --set project.enabled=true
# Deploy the External Secrets operator
helm install cluster-externalsecrets-operator startx/cluster-externalsecrets -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml --set operator.enabled=true && sleep 30
# Approve the first install plan (manual approval)
oc patch installplan $(oc get installplan -n external-secrets-operator -o jsonpath='{.items[0].metadata.name}') -n external-secrets-operator --type merge -p '{"spec":{"approved":true}}'
# Deploy External Secrets and the stores
helm install cluster-externalsecrets-app startx/cluster-externalsecrets -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml --set externalsecrets_config.enabled=true,externalsecrets_stores.enabled=true
```

## Values files

- **startx** : operator on infra nodes, External Secrets, no store (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml))
- **startx_noinfra** : the same without the infra node placement of the operator (see [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx_noinfra.yaml))

```bash
helm install cluster-externalsecrets startx/cluster-externalsecrets -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml
```

## Values dictionary

### Chart level

| Key | Default | Description |
| --- | --- | --- |
| `context.*` | `default-externalsecrets` app | STARTX deployment context (labels of every object) |

### External Secrets deployment (`externalsecrets_config`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled`, `hooked` | `false`, `false` | Render the cluster scoped `ExternalSecretsConfig` named `cluster`. `hooked` renders it as a post-install hook |
| `apiVersion` | `operator.openshift.io/v1alpha1` | API version of the `ExternalSecretsConfig` |
| `spec` | log level 1, any egress for the core controller | `ExternalSecretsConfig` spec (YAML) |

The default spec below lets the core controller reach any endpoint. Narrow its `egress` rules to the API server and to
the providers of the stores when needed:

```yaml
externalsecrets_config:
  spec: |
    appConfig:
      logLevel: 1
    controllerConfig:
      networkPolicies:
        - componentName: ExternalSecretsCoreController
          name: allow-external-secrets-egress
          egress:
            - {}
```

The operator renders each entry of `controllerConfig.networkPolicies` as a NetworkPolicy of the `external-secrets`
namespace, with a name prefixed with `eso-user-`. The egress of the core controller is owned by this chart only: a
chart that deploys a provider in the cluster, such as the Bitwarden bridge of cluster-bitwarden, never changes the
`ExternalSecretsConfig`. With the default spec above, the core controller already reaches such a provider. When the
egress is narrowed, add the rule to the provider in this spec, see
[Bitwarden or Vaultwarden vault](#bitwarden-or-vaultwarden-vault).

### Cluster secret stores (`externalsecrets_stores`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Render the `ClusterSecretStore` objects of the list |
| `apiVersion` | `external-secrets.io/v1` | API version of the stores |
| `list[].name`, `enabled` | `mystore`, `true` | Name of the store, and its switch |
| `list[].spec` | HashiCorp Vault example | `ClusterSecretStore` spec (YAML), see the [providers](https://external-secrets.io/latest/provider/) |

With the Red Hat operator, the `kubernetes` provider cannot use the `auth.serviceAccount` method: the External Secrets
controller is not allowed to create `serviceaccounts/token`. Use `auth.token` (tested with a Secret of type
`kubernetes.io/service-account-token`) or `auth.cert` instead.

### Sub-charts

`project` (namespace) and `operator` (OLM subscription and OperatorGroup of the External Secrets operator) are the
STARTX basic charts, see their own documentation. The chart objects use Argo CD sync waves: project (-10),
OperatorGroup (-6), Subscription (-5), `ExternalSecretsConfig` (1), `ClusterSecretStore` (20).

## Bitwarden or Vaultwarden vault

The native Bitwarden provider of External Secrets targets Bitwarden Secrets Manager, which Vaultwarden does not
provide. A Bitwarden Password Manager or Vaultwarden vault is read through a bridge: the Bitwarden CLI in `bw serve`
mode, and webhook `ClusterSecretStore` objects. The bridge, its image, its secret zero and its stores are deployed by
the [cluster-bitwarden](https://helm-repository.readthedocs.io/en/latest/charts/cluster-bitwarden) chart.

The two charts share one boundary: the `ExternalSecretsConfig` named `cluster` belongs to this chart. cluster-bitwarden
never creates or changes it, and only renders the ingress NetworkPolicy of the bridge. The egress of the core controller
to the bridge is declared here:

- with the default spec of this chart (`egress: [{}]`, any egress), the core controller already reaches the bridge:
  there is nothing to add;
- when the egress is narrowed, add a rule to the bridge next to the other rules (DNS, API server, other providers).
  With the default names of cluster-bitwarden (the other rules are not shown):

```yaml
externalsecrets_config:
  spec: |
    appConfig:
      logLevel: 1
    controllerConfig:
      networkPolicies:
        - componentName: ExternalSecretsCoreController
          name: allow-egress-to-bitwarden-cli
          egress:
            - to:
                - namespaceSelector:
                    matchLabels:
                      kubernetes.io/metadata.name: default-bitwarden
                  podSelector:
                    matchLabels:
                      app.kubernetes.io/name: bitwarden-cli
              ports:
                - protocol: TCP
                  port: 8087
```

The operator then creates the NetworkPolicy `eso-user-allow-egress-to-bitwarden-cli` in the `external-secrets`
namespace.

## Procedures

### Operator update

The subscription uses a manual install plan approval and a `startingCSV` (`operator.subscription.version`) that only
pins the first installation. To upgrade, approve the pending install plan, then align `operator.subscription.version`.
For a new minor stream, change `operator.subscription.operator.channel` first.

```bash
oc get installplan -n external-secrets-operator
oc patch installplan <name> -n external-secrets-operator --type merge -p '{"spec":{"approved":true}}'
```

### Adopting an existing installation

The chart can take over an External Secrets Operator installed by hand or from the console, without recreating the
operator, its configuration or any Secret produced by External Secrets. Tested on OpenShift 4.22 with OpenShift GitOps
(Argo CD 3) and the 1.2 operator: the synchronized Secrets kept their UID, creation timestamp and resource version,
the CSV and the operator pod were not touched, and a second sync changed nothing.

Values reproducing the existing objects:

- `project.enabled: false` when the operator namespace already exists. When the chart manages it, the `project`
  sub-chart adds its labels and annotations, including `openshift.io/cluster-monitoring: "true"`: the platform
  monitoring then scrapes the namespace.
- `operator.operatorGroup.name`: the exact name of the existing OperatorGroup, with `operator.operatorGroup.enabled:
  true`. The console generates a name such as `external-secrets-operator-xxxxx`. Never let a second OperatorGroup be
  created in the namespace: the CSV fails with `TooManyOperatorGroups`.
- `operator.subscription`: the channel, approval, catalog source and version of the existing Subscription. The chart
  renders `startingCSV` as `<csv>.<version>`, for example `openshift-external-secrets-operator.v1.2.1`.
- `externalsecrets_config.spec`: the exact spec of the existing `ExternalSecretsConfig`.
- `externalsecrets_stores.list`: the existing stores with their exact spec. The webhook stores of a Bitwarden bridge
  can stay in this list, or move later to cluster-bitwarden with the bridge (see its README, *Adopting an existing
  bridge*). A store must never be rendered by two Applications. To move them, remove them from this list and sync
  without prune, then sync cluster-bitwarden. Until then this Application shows them as `requires pruning`, with a
  `SharedResourceWarning` once the cluster-bitwarden Application exists: this is expected. Never sync this Application
  with prune before cluster-bitwarden is synced, it would delete the stores.
- A Bitwarden bridge is not part of this chart: leave it in place, and adopt it afterwards with cluster-bitwarden.

Argo CD Applications for the adoption. They differ from the examples of [Deploy with ArgoCD](#deploy-with-argocd),
which are meant for a new installation:

- `syncOptions`: `ServerSideApply=true` (objects created from the console or with `oc create` have no
  `last-applied-configuration`), `RespectIgnoreDifferences=true` and `SkipDryRunOnMissingResource=true`;
- `ignoreDifferences` on `/metadata/annotations/olm.providedAPIs` of the OperatorGroup: the `operator` sub-chart
  renders it empty and OLM fills it. With `RespectIgnoreDifferences=true`, Argo CD keeps the live value;
- no `resources-finalizer.argocd.argoproj.io` finalizer: deleting an Application then leaves every object in place,
  which is the rollback. A cascade deletion would delete the `ExternalSecretsConfig` and the stores;
- no automated sync and no prune during the adoption. Sync by hand in the order project, operator, app, and wait for
  `Synced` and `Healthy` before the next one. Once the adoption is validated, switch to `automated` with
  `selfHeal: true` and `prune: false`.

Before the first sync, read the diff of each Application. Only metadata is expected: the labels and annotations of the
chart, the sync waves and the Argo CD tracking annotation. Stop if a line of the spec of the Subscription, the
OperatorGroup, the `ExternalSecretsConfig` or a store changes, or if a second OperatorGroup appears, and fix the values
first. To prove that no Secret was recreated, compare the list before and after the sync:

```bash
oc get secret -A -o jsonpath='{range .items[?(@.metadata.ownerReferences[0].kind=="ExternalSecret")]}{.metadata.namespace}/{.metadata.name} {.metadata.uid} {.metadata.creationTimestamp}{"\n"}{end}' | sort > secrets-before.txt
```

With helm alone, `helm install` refuses an existing object that does not carry the `meta.helm.sh/release-name` and
`meta.helm.sh/release-namespace` annotations and the `app.kubernetes.io/managed-by: Helm` label: add them to the
existing objects first.

### Uninstall

Delete first the `ExternalSecret` objects that use the stores, then remove the releases in reverse order (tested on
OpenShift 4.22 with the 1.2 operator):

```bash
helm uninstall cluster-externalsecrets-app
helm uninstall cluster-externalsecrets-operator
oc delete csv <csv> -n external-secrets-operator
helm uninstall cluster-externalsecrets-project
```

1. App: the `ExternalSecretsConfig` carries the finalizer
   `externalsecretsconfigs.operator.openshift.io/external-secrets-controller`, which the operator removes, so the app
   goes before the operator. The `ExternalSecretsConfig` and the `ClusterSecretStore` objects are deleted. Deleting the `ExternalSecretsConfig` does not remove External Secrets
   itself: the `external-secrets` namespace stays, with its controller, webhook and cert-controller pods running and
   its `eso-sys-*` / `eso-user-*` NetworkPolicies.
2. Operator: the Subscription and the OperatorGroup are deleted, but OLM keeps the CSV. Delete it by hand to remove the
   operator.
3. Project: the `external-secrets-operator` namespace is deleted.

After these steps, the following objects are left on the cluster, on purpose:

- the `external-secrets` namespace, with the External Secrets pods still running and their `eso-sys-*` / `eso-user-*`
  NetworkPolicies;
- the `externalsecret-validate` and `secretstore-validate` ValidatingWebhookConfigurations (`failurePolicy: Fail`),
  which point to the webhook of that namespace;
- the ClusterRoles and ClusterRoleBindings of External Secrets;
- the `ExternalSecretsManager` named `cluster`;
- the CRDs (`*.external-secrets.io`, and the `externalsecretsconfigs` and `externalsecretsmanagers` CRDs of
  `operator.openshift.io`).

To remove External Secrets for good, follow the uninstall procedure of the
[External Secrets Operator for Red Hat OpenShift documentation](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/security_and_compliance/external-secrets-operator-for-red-hat-openshift).
Delete the two ValidatingWebhookConfigurations together with the `external-secrets` namespace, or before it: once the
webhook is gone, they reject every creation of an `ExternalSecret` or a `SecretStore` in the cluster.

## Deploy with ArgoCD

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-externalsecrets/examples/argocd/
oc apply -k .
```

### Applications

The `examples/argocd` folder holds the AppProject and the three Applications (project, operator, app) of the standard
pattern, all with `values-startx_noinfra.yaml`.

| Application                        | Wave   | Enabled flags                                                  | Destination                 |
| ---------------------------------- | ------ | -------------------------------------------------------------- | --------------------------- |
| `cluster-externalsecrets-project`  | `"1"`  | `project.enabled: true`, all others `false`                    | `external-secrets-operator` |
| `cluster-externalsecrets-operator` | `"5"`  | `operator.enabled: true`, all others `false`                   | `external-secrets-operator` |
| `cluster-externalsecrets-app`      | `"10"` | `externalsecrets_config.enabled: true`, all others `false`     | `external-secrets-operator` |

The Helm sources use the range `targetRevision: 21.3.x`: pin an exact version in production. The `-operator` and `-app`
Applications carry the `resources-finalizer.argocd.argoproj.io` finalizer, the `-project` Application has none and
creates the namespace (`CreateNamespace=true`). The `-operator` Application ignores the `olm.providedAPIs` annotation
of the OperatorGroup, which OLM fills (`RespectIgnoreDifferences=true`), and the `-app` Application ignores the
finalizer the operator sets on the `ExternalSecretsConfig`. To take over an installation made by hand, see
[Adopting an existing installation](#adopting-an-existing-installation). The first install plan of the operator has to
be approved (see Operator update) before `cluster-externalsecrets-app` can sync. To add stores, set
`externalsecrets_stores.enabled: true` in the app Application and list them. For a Bitwarden or Vaultwarden vault, deploy
the Applications of cluster-bitwarden after this one. Delete the Applications in reverse order (`-app`, then
`-operator`, then `-project`).

## History

| Release  | Date       | Description                                            |
| -------- | ---------- | ------------------------------------------------------ |
| 21.3.419 | 2026-11-30 | Initial chart creation |
| 21.3.423 | 2026-12-01 | publish stable update for the full repository |
| 21.3.425 | 2026-12-01 | publish stable update for the full repository |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
