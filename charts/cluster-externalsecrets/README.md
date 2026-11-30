# ![cluster-externalsecrets](https://helm-repository.readthedocs.io/en/latest/img/cluster-externalsecrets.svg "Cluster Chart : External Secrets") Cluster Chart : External Secrets
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--externalsecrets-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+externalsecrets+startx)

This helm chart is used to deploy the External Secrets Operator for Red Hat OpenShift. It installs the operator, the
`ExternalSecretsConfig` that makes it deploy External Secrets, and a list of `ClusterSecretStore` objects for any
provider supported by External Secrets (HashiCorp Vault, cloud secret managers...).

It can also deploy a bridge to a Bitwarden or Vaultwarden vault: the Bitwarden CLI in `bw serve` mode, read by three
webhook `ClusterSecretStore` objects. The credentials of the vault account (the secret zero) are never rendered by the
chart: they are expected in a Secret created out of Git.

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
| FIPS | The operator CSV declares `features.operators.openshift.io/fips-compliant: "true"`. The Bitwarden bridge does not: the Bitwarden CLI is a Node.js application with no documented FIPS validation, and Vaultwarden is not FIPS validated either |
| Bitwarden bridge | A Bitwarden or Vaultwarden account with a personal API key, and the Secret zero `bitwarden.secretName` created by hand before the bridge (see the procedure). Vaultwarden 1.37.4 or later needs a Bitwarden CLI 2026.8.0 or later (default `2026.10.1`) |
| Bridge image | No default image: set `bitwarden.image` or `bitwarden.build.enabled`. The image needs the Bitwarden CLI (`bw`), `/bin/sh` and `curl` (liveness probe). See [Bridge image](#bridge-image) |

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

- **startx** : operator on infra nodes, External Secrets, no store, and the in-cluster build of the Bitwarden CLI image ready for the bridge (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx.yaml))
- **startx_noinfra** : the same without the infra node placement of the operator (see [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx_noinfra.yaml))
- **startx_noinfra-bitwarden** : the same, plus the Bitwarden bridge built in the cluster and its three stores. The secret zero `bitwarden-cli` must exist first (see [values-startx_noinfra-bitwarden.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-externalsecrets/values-startx_noinfra-bitwarden.yaml))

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

When `bitwarden.enabled` is set, the chart appends to `controllerConfig.networkPolicies` an egress rule named
`allow-egress-to-<bitwarden.name>`, from the core controller to the port of the bridge. The operator prefixes the names
of these policies with `eso-user-`.

### Cluster secret stores (`externalsecrets_stores`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Render the `ClusterSecretStore` objects of the list |
| `apiVersion` | `external-secrets.io/v1` | API version of the stores, also used by the stores of the Bitwarden bridge |
| `list[].name`, `enabled` | `mystore`, `true` | Name of the store, and its switch |
| `list[].spec` | HashiCorp Vault example | `ClusterSecretStore` spec (YAML), see the [providers](https://external-secrets.io/latest/provider/) |

With the Red Hat operator, the `kubernetes` provider cannot use the `auth.serviceAccount` method: the External Secrets
controller is not allowed to create `serviceaccounts/token`. Use `auth.token` (tested with a Secret of type
`kubernetes.io/service-account-token`) or `auth.cert` instead.

### Bitwarden bridge (`bitwarden`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Deploy the bridge: entrypoint ConfigMap, Deployment, Service and NetworkPolicy. Independent of `externalsecrets_stores` |
| `name`, `namespace` | `bitwarden-cli`, `""` | Name of the bridge objects, and their namespace (empty: the project namespace). The namespace must exist |
| `image`, `imagePullSecret` | `""`, `""` | Image of the Bitwarden CLI (there is no official one): `@bitwarden/cli` on a Node.js image, with `curl` for the liveness probe. Required unless `build.enabled`. Optional pull secret |
| `build.enabled`, `baseImage`, `cliVersion` | `false`, `ubi9/nodejs-22-minimal` (pinned), `2026.10.1` | Build the image in the cluster: BuildConfig installing `@bitwarden/cli` from the npm registry on a Node.js 22 or later base image |
| `build.outputImage` | `""` | Image pushed by the build (`registry/repository:tag`). Empty: ImageStreamTag `<name>:<cliVersion>` in the internal registry |
| `build.pushSecret`, `build.pullSecret` | `""`, `""` | Existing Secrets to push `outputImage` and to pull `baseImage` (optional) |
| `secretName` | `bitwarden-cli` | Existing Secret (secret zero) loaded as environment variables: `BW_HOST`, `BW_CLIENTID`, `BW_CLIENTSECRET`, `BW_PASSWORD`. Never rendered by the chart |
| `port` | `8087` | Port of `bw serve` and of the Service |
| `ca.certificate` | `""` | Inline PEM CA certificate(s) of the vault, rendered in the ConfigMap `<name>-ca` |
| `ca.injectTrustedBundle` | `false` | Inject the cluster trusted CA bundle (system CAs and proxy `trustedCA`) in the ConfigMap `<name>-ca` |
| `ca.configMap`, `ca.key` | `""`, `ca-bundle.crt` | Existing ConfigMap holding the CA bundle, and its key. `ca.key` is ignored with `ca.injectTrustedBundle`, which always uses `ca-bundle.crt` |
| `resources` | 100m / 128Mi, limit 256Mi | Resources of the bridge container |
| `networkPolicy.enabled` | `true` | Ingress NetworkPolicy `allow-eso-to-<name>`: only the External Secrets core controller can reach `bw serve` |
| `networkPolicy.controllerNamespace`, `controllerPodLabels` | `external-secrets`, `app.kubernetes.io/name: external-secrets` | Namespace and labels of the core controller pods |
| `stores.enabled`, `refreshInterval` | `true`, `60` | Render the webhook stores, revalidated every `refreshInterval` seconds |
| `stores.login`, `stores.fields`, `stores.notes` | `bitwarden-login`, `bitwarden-fields`, `bitwarden-notes` | Names of the stores reading the login of an item (`remoteRef.property`: `username`, `password`, `totp`...), one of its custom fields (`remoteRef.property`: name of the field) and its notes. An empty name skips the store |

The CA sources are mutually exclusive: the chart fails when more than one of `ca.certificate`, `ca.injectTrustedBundle`
and `ca.configMap` is set. The selected bundle is given to the CLI with `NODE_EXTRA_CA_CERTS`.

### Sub-charts

`project` (namespace) and `operator` (OLM subscription and OperatorGroup of the External Secrets operator) are the
STARTX basic charts, see their own documentation. The chart objects use Argo CD sync waves: project (-10),
OperatorGroup (-6), Subscription (-5), `ExternalSecretsConfig` (1), CA and entrypoint ConfigMaps, NetworkPolicy,
ImageStream (without `build.outputImage`) and BuildConfig of the bridge (5), Deployment and Service of the bridge (10),
`ClusterSecretStore` (20).

## Procedures

### Bitwarden or Vaultwarden bridge

Vaultwarden implements the client API of the Bitwarden Password Manager. The native Bitwarden provider of External
Secrets targets Bitwarden Secrets Manager, another product with its own API, which Vaultwarden does not provide.
The chart therefore follows the [Bitwarden example](https://external-secrets.io/latest/examples/bitwarden/) of External
Secrets: the Bitwarden CLI runs `bw serve`, a local REST API on top of the vault, and three `webhook` stores read the
items through it:

| Store | URL | Result |
| --- | --- | --- |
| `bitwarden-login` | `http://<name>.<namespace>.svc:<port>/object/item/{{ .remoteRef.key }}` | `$.data.login.{{ .remoteRef.property }}` |
| `bitwarden-fields` | same URL | `$.data.fields[?@.name=="{{ .remoteRef.property }}"].value` |
| `bitwarden-notes` | same URL | `$.data.notes` |

Other endpoints of `bw serve` are read with a store of `externalsecrets_stores.list`. For instance the attachments of
an item (`remoteRef.key`: id of the item, `remoteRef.property`: id of the attachment):

```yaml
externalsecrets_stores:
  enabled: true
  list:
    - name: bitwarden-attachments
      enabled: true
      spec: |
        provider:
          webhook:
            url: "http://bitwarden-cli.external-secrets-operator.svc:8087/object/attachment/{{ .remoteRef.property }}?itemid={{ .remoteRef.key }}"
            result: {}
```

The `{{ .remoteRef.* }}` expressions of the store specs are rendered as they are: they are read by External Secrets,
not by Helm.

`bw serve` has no authentication, and the traffic between External Secrets and the bridge is plain HTTP inside the
cluster. The NetworkPolicy of the bridge only lets the core controller in, and the egress rule added to the
`ExternalSecretsConfig` only lets the core controller out to the bridge: keep `bitwarden.networkPolicy.enabled`.

1. Create a dedicated account in the vault and its personal API key (account settings of the web vault). The items
   External Secrets has to read must be visible to this account: in its personal vault, or in a collection of an
   organization it belongs to.
2. Create the secret zero in the namespace of the bridge (see below).
3. Deploy the bridge, with `bitwarden.build.enabled` or your own image in `bitwarden.image`, and the CA of the vault in
   `bitwarden.ca` when its certificate is not signed by a public CA.
4. Check that the stores are `Valid`, then reference them in an `ExternalSecret` (example below).

### Bridge image

There is no official image of the Bitwarden CLI, and the chart sets no default image. Whatever its origin, the image
must provide the `bw` command, `/bin/sh` (entrypoint) and `curl` (liveness probe), and a CLI version supported by the
vault (Vaultwarden 1.37.4 or later needs a Bitwarden CLI 2026.8.0 or later).

- **Cluster with internet access**: the [Bitwarden example](https://external-secrets.io/latest/examples/bitwarden/) of
  External Secrets suggests a community image (`ghcr.io/charlesthomas/bitwarden-cli`) or a Dockerfile to build your
  own. Set it in `bitwarden.image`, after checking that it ships `curl` and a recent enough CLI. Community images are
  not tested with this chart.
- **Disconnected or FIPS cluster**: build the image yourself on a Red Hat UBI Node.js image. With
  `bitwarden.build.enabled`, the chart renders a BuildConfig that installs `@bitwarden/cli` (`build.cliVersion`) from
  the npm registry (through the cluster proxy, or an npm mirror) on `build.baseImage` (`ubi9/nodejs-22-minimal`). By
  default the build pushes to an ImageStreamTag, so the internal registry must be enabled (`managementState:
  Managed`); set `build.outputImage` to push to another registry. You can also build the same image in your own
  pipeline and give it in `bitwarden.image`. The image is not FIPS validated (see the requirements).

### Secret zero

The bridge reads the credentials of the vault account from the Secret `bitwarden.secretName`. This Secret is the secret
zero of the chain: it cannot come from the vault it opens, so it is created by hand (or by another secret management
tool), out of Git, before the bridge. The chart never renders it.

| Key | Content |
| --- | --- |
| `BW_HOST` | URL of the vault, such as `https://vault.example.com` |
| `BW_CLIENTID`, `BW_CLIENTSECRET` | Personal API key of the account (`bw login --apikey`) |
| `BW_PASSWORD` | Master password of the account, to unlock the vault (`bw unlock --passwordenv`) |

```bash
# Values typed in a local file, kept out of Git and removed once the Secret is created
oc create secret generic bitwarden-cli -n external-secrets-operator --from-env-file=bitwarden-cli.env
rm -f bitwarden-cli.env
```

The entrypoint of the bridge runs `bw config server`, `bw logout`, `bw config server` again, `bw login --apikey`,
`bw unlock --passwordenv`, then `bw serve`. The logout is needed because a restart of the container (not of the pod)
keeps the `/tmp` volume and the logged in state of the CLI: without it, `bw config server` and `bw login` fail and the
container loops in `CrashLoopBackOff`. The first `bw config server`, allowed to fail while the CLI is still logged in,
makes sure the CLI never calls the default Bitwarden server. The script never prints the variables, so the logs hold
no secret. `bw serve` ignores `SIGTERM`, so the pod has a short `terminationGracePeriodSeconds` (5) to stop quickly.

### Order of creation

A store created before the bridge answers stays in error (`InvalidProviderConfig`) until it is validated again. Two
mechanisms avoid it:

- the Argo CD sync waves create the stores (20) after the Deployment and the Service of the bridge (10);
- `bitwarden.stores.refreshInterval` (60 seconds) makes External Secrets validate the stores again on its own, for
  instance after a restart of the bridge or a manual `helm install` of every object at once.

The Deployment of the bridge starts together with the first in-cluster build, with helm as with Argo CD (which does not
wait for the build), and stays in `ImagePullBackOff` until the image exists (1 to 2 minutes), then starts on its own.
This is expected.

### Bridge update

The Deployment references the image by its tag (`bitwarden.build.cliVersion`), without any ImageStream trigger: a new
build on the same tag does not redeploy the bridge. Change `cliVersion` to build a new CLI version and roll it out.

The pod template carries the `checksum/entrypoint` annotation, and `checksum/ca` with `bitwarden.ca.certificate`: a
`helm upgrade` that changes the entrypoint, the port or the inline CA restarts the bridge. The chart cannot see the
content of the trusted bundle or of an existing ConfigMap: after a CA change there, restart the bridge with
`oc rollout restart deployment/<bitwarden.name>`.

The bridge keeps a single `bw` session, so its Deployment uses the `Recreate` strategy. During a redeployment the
stores are not `Valid` for about 30 seconds, then recover on their own with `refreshInterval`.

### Read an item

`remoteRef.key` is the id (UUID) of the item, shown in the URL of the item in the web vault, or by
`bw list items --search <name>`.

```yaml
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: myapp-db
  namespace: myapp
spec:
  refreshInterval: 1h
  secretStoreRef:
    kind: ClusterSecretStore
    name: bitwarden-login
  target:
    name: myapp-db
  data:
    - secretKey: username
      remoteRef:
        key: 0b1e5c8a-3f2d-4c7e-9a61-2d4f8e7b1c90
        property: username
    - secretKey: password
      remoteRef:
        key: 0b1e5c8a-3f2d-4c7e-9a61-2d4f8e7b1c90
        property: password
```

```bash
oc get clustersecretstore bitwarden-login bitwarden-fields bitwarden-notes
oc get externalsecret myapp-db -n myapp
```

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
- `externalsecrets_stores.list`: the existing stores with their exact spec. A webhook store that the bridge section
  does not render (attachments for instance) goes in this list.
- The bridge: adopt it last, or keep `bitwarden.enabled: false` and leave it out of the chart. See below.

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

Adoption of the bridge (`bitwarden.enabled: true`):

- set `bitwarden.name`, `namespace`, `image`, `secretName`, `port` and `resources` to the existing values. The
  Deployment selector of the chart is `app.kubernetes.io/name: <bitwarden.name>`: it must match the existing one, which
  is immutable. Reference an existing CA ConfigMap with `bitwarden.ca.configMap` only if the bridge mounts one;
  ConfigMaps owned by other operators must not be adopted;
- the chart applies its own entrypoint, environment, termination grace period and `checksum/entrypoint` annotation,
  so the adoption restarts the bridge once. With the `Recreate` strategy the bridge is unavailable for 30 to 40
  seconds. The stores become `Valid` again on their own and the synchronized Secrets stay in place: a bridge that does
  not answer is a connection error for External Secrets, which keeps the Secret;
- the chart appends the egress rule `allow-egress-to-<bitwarden.name>` to the `ExternalSecretsConfig`: the operator
  creates the NetworkPolicy `eso-user-allow-egress-to-<bitwarden.name>` in the `external-secrets` namespace;
- sync it in a maintenance window, after the operator and the configuration are adopted.

Check the `deletionPolicy` of the `ExternalSecret` objects before any change of the bridge or of its vault account.
The webhook provider treats an HTTP 404 of the bridge (an item no longer visible to its account) as a deleted secret:
with `deletionPolicy: Delete` or `Merge`, the data of the Secret is removed. `Retain`, the default, keeps the Secret.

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
   goes before the operator. The `ExternalSecretsConfig`, the bridge, its BuildConfig and ImageStream and the
   `ClusterSecretStore` objects are deleted. Deleting the `ExternalSecretsConfig` does not remove External Secrets
   itself: the `external-secrets` namespace stays, with its controller, webhook and cert-controller pods running and
   its `eso-sys-*` / `eso-user-*` NetworkPolicies.
2. Operator: the Subscription and the OperatorGroup are deleted, but OLM keeps the CSV. Delete it by hand to remove the
   operator.
3. Project: the `external-secrets-operator` namespace is deleted, with the secret zero.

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
pattern. The project and operator Applications use `values-startx_noinfra.yaml`, the app Application uses
`values-startx_noinfra-bitwarden.yaml`.

| Application                        | Wave   | Enabled flags                                                               | Destination                 |
| ---------------------------------- | ------ | --------------------------------------------------------------------------- | --------------------------- |
| `cluster-externalsecrets-project`  | `"1"`  | `project.enabled: true`, all others `false`                                 | `external-secrets-operator` |
| `cluster-externalsecrets-operator` | `"5"`  | `operator.enabled: true`, all others `false`                                | `external-secrets-operator` |
| `cluster-externalsecrets-app`      | `"10"` | `externalsecrets_config`, `bitwarden` enabled, `project`/`operator` `false` | `external-secrets-operator` |

The Helm sources use the range `targetRevision: 21.3.x`: pin an exact version in production. The `-operator` and `-app`
Applications carry the `resources-finalizer.argocd.argoproj.io` finalizer, the `-project` Application has none and
creates the namespace (`CreateNamespace=true`). The `-operator` Application ignores the `olm.providedAPIs` annotation
of the OperatorGroup, which OLM fills (`RespectIgnoreDifferences=true`), and the `-app` Application ignores the
finalizer the operator sets on the `ExternalSecretsConfig`. To take over an installation made by hand, see
[Adopting an existing installation](#adopting-an-existing-installation). The first install plan of the operator has to
be approved (see Operator update), and the secret zero has to exist, before `cluster-externalsecrets-app` can sync.
Without the Bitwarden bridge, use `values-startx_noinfra.yaml` for the app Application, set `bitwarden.enabled: false`
and `externalsecrets_stores.enabled: true`, and list your stores. Delete the Applications in reverse order (`-app`, then
`-operator`, then `-project`).

## History

| Release  | Date       | Description                                            |
| -------- | ---------- | ------------------------------------------------------ |
| 21.3.419 | 2026-11-30 | Initial chart creation |
