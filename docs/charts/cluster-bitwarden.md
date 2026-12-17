# ![cluster-bitwarden](https://helm-repository.readthedocs.io/en/latest/img/cluster-bitwarden.svg "Cluster Chart : Bitwarden bridge") Cluster Chart : Bitwarden bridge
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--bitwarden-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+bitwarden+startx)

This helm chart is used to connect the External Secrets Operator to a Bitwarden or Vaultwarden vault. It deploys the
Bitwarden CLI in `bw serve` mode (a local REST API on top of the vault) and the webhook `ClusterSecretStore` objects
that read the items through it, following the [Bitwarden example](https://external-secrets.io/latest/examples/bitwarden/)
of External Secrets. It can also build the image of the Bitwarden CLI in the cluster.

The credentials of the vault account (the secret zero) are never rendered by the chart: they are expected in a Secret
created out of Git. The External Secrets Operator itself, its `ExternalSecretsConfig` and its network policies are
managed by the [cluster-externalsecrets](https://helm-repository.readthedocs.io/en/latest/charts/cluster-externalsecrets)
chart: this chart never creates or changes them.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

| Requirement | Detail |
| --- | --- |
| OpenShift | Tested on OpenShift 4.22 (FIPS). The `kubeVersion` of the chart requires Kubernetes 1.30 or later |
| External Secrets | The External Secrets Operator for Red Hat OpenShift 1.2 with its `ExternalSecretsConfig`, deployed by [cluster-externalsecrets](https://helm-repository.readthedocs.io/en/latest/charts/cluster-externalsecrets). The stores use the `external-secrets.io/v1` API |
| Network policies | The egress of the External Secrets core controller must allow the bridge. The default spec of cluster-externalsecrets allows any egress, which is enough. See [Network policies](#network-policies) when it is narrowed |
| Vault account | A Bitwarden or Vaultwarden account with a personal API key, and the Secret zero `bitwarden.secretName` created by hand before the bridge (see [Secret zero](#secret-zero)). Vaultwarden 1.37.4 or later needs a Bitwarden CLI 2026.8.0 or later (default `2026.10.1`) |
| Bridge image | No default image: set `bitwarden.image` or `bitwarden.build.enabled`. The image needs the Bitwarden CLI (`bw`), `/bin/sh` and `curl` (liveness probe). See [Bridge image](#bridge-image) |
| FIPS | The Bitwarden CLI is a Node.js application with no documented FIPS validation, and Vaultwarden is not FIPS validated either |

## What the chart renders

| Object | Name | Switch |
| --- | --- | --- |
| Namespace (`project` sub-chart) | `project.project.name` (`default-bitwarden`) | `project.enabled` |
| NetworkPolicy (ingress of the bridge) | `bitwarden.networkPolicy.name` (`allow-eso-to-<name>`) | `bitwarden.enabled` and `bitwarden.networkPolicy.enabled` |
| ConfigMap of the CA | `<name>-ca` | `bitwarden.enabled` and `bitwarden.ca.certificate` or `bitwarden.ca.injectTrustedBundle` |
| ConfigMap of the entrypoint | `bitwarden.entrypointConfigMap` (`<name>-entrypoint`) | `bitwarden.enabled` |
| ImageStream and BuildConfig | `<name>` (ImageStream only without `build.outputImage`) | `bitwarden.enabled` and `bitwarden.build.enabled` |
| Deployment | `bitwarden.name` (`bitwarden-cli`) | `bitwarden.enabled` |
| Service | `bitwarden.serviceName` (`<name>`) | `bitwarden.enabled` |
| ClusterSecretStore (webhook), cluster scoped | `bitwarden.stores.list[].name` | `bitwarden.enabled`, `bitwarden.stores.enabled` and `list[].enabled` |

`<name>` is `bitwarden.name`. Every object of the bridge goes in `bitwarden.namespace` (default: the project namespace
`default-bitwarden`), which must exist. The chart objects use Argo CD sync waves: project (-10), NetworkPolicy, CA and
entrypoint ConfigMaps, ImageStream and BuildConfig (5), Deployment and Service (10), `ClusterSecretStore` (20).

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
helm show chart startx/cluster-bitwarden
```

### 4. Install this chart

```bash
helm install cluster-bitwarden startx/cluster-bitwarden
```

## Default values

The default `values.yaml` renders nothing: the bridge needs an image and a secret zero. Complete deployment with the
`values-startx.yaml` values :

- 1 **namespace:** named **default-bitwarden**
- 1 **buildconfig** and **imagestream:** named **bitwarden-cli**, Bitwarden CLI **2026.10.1** on
  `ubi9/nodejs-22-minimal`, pushed to the internal registry
- 1 **deployment** and **service:** named **bitwarden-cli**, `bw serve` on port **8087**, credentials read from the
  Secret **bitwarden-cli**
- 1 **networkpolicy:** named **allow-eso-to-bitwarden-cli**, only the External Secrets core controller can reach the
  bridge
- 4 **clustersecretstore:** **bitwarden-login**, **bitwarden-fields**, **bitwarden-notes** and
  **bitwarden-attachments**, revalidated every 60 seconds

```bash
# Create the project
helm install cluster-bitwarden-project startx/cluster-bitwarden -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-bitwarden/values-startx.yaml --set project.enabled=true,bitwarden.enabled=false
# Create the secret zero (see Secret zero)
oc create secret generic bitwarden-cli -n default-bitwarden --from-env-file=bitwarden-cli.env
# Deploy the bridge and its stores
helm install cluster-bitwarden-app startx/cluster-bitwarden -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-bitwarden/values-startx.yaml
```

## Values files

- **startx** : the bridge built in the cluster and its four stores, in the `default-bitwarden` namespace. The secret
  zero `bitwarden-cli` must exist first (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-bitwarden/values-startx.yaml))

```bash
helm install cluster-bitwarden startx/cluster-bitwarden -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-bitwarden/values-startx.yaml
```

## Values dictionary

### Chart level

| Key | Default | Description |
| --- | --- | --- |
| `context.*` | `default-bitwarden` app | STARTX deployment context (labels of every object) |

### Bitwarden bridge (`bitwarden`)

| Key | Default | Description |
| --- | --- | --- |
| `enabled` | `false` | Deploy the bridge: entrypoint ConfigMap, Deployment, Service, NetworkPolicy and stores |
| `name` | `bitwarden-cli` | Name of the Deployment, value of its selector label `app.kubernetes.io/name` (immutable), and prefix of the other default names |
| `namespace` | `""` | Namespace of the bridge (empty: the project namespace). It must exist |
| `image`, `imagePullSecret` | `""`, `""` | Image of the Bitwarden CLI (there is no official one): `@bitwarden/cli` on a Node.js image, with `curl` for the liveness probe. Required unless `build.enabled`. Optional pull secret |
| `build.enabled`, `baseImage`, `cliVersion` | `false`, `ubi9/nodejs-22-minimal` (pinned), `2026.10.1` | Build the image in the cluster: BuildConfig installing `@bitwarden/cli` from the npm registry on a Node.js 22 or later base image |
| `build.outputImage` | `""` | Image pushed by the build (`registry/repository:tag`). Empty: ImageStreamTag `<name>:<cliVersion>` in the internal registry |
| `build.pushSecret`, `build.pullSecret` | `""`, `""` | Existing Secrets to push `outputImage` and to pull `baseImage` (optional) |
| `secretName` | `bitwarden-cli` | Existing Secret (secret zero) loaded as environment variables: `BW_HOST`, `BW_CLIENTID`, `BW_CLIENTSECRET`, `BW_PASSWORD`. Never rendered by the chart |
| `entrypointConfigMap` | `""` | Name of the entrypoint ConfigMap (empty: `<name>-entrypoint`) |
| `serviceName`, `port` | `""`, `8087` | Name of the Service (empty: `<name>`) and port of `bw serve` and of the Service. Both are part of the URL of the stores |
| `ca.certificate` | `""` | Inline PEM CA certificate(s) of the vault, rendered in the ConfigMap `<name>-ca` |
| `ca.injectTrustedBundle` | `false` | Inject the cluster trusted CA bundle (system CAs and proxy `trustedCA`) in the ConfigMap `<name>-ca` |
| `ca.configMap`, `ca.key` | `""`, `ca-bundle.crt` | Existing ConfigMap holding the CA bundle, and its key. `ca.key` is ignored with `ca.injectTrustedBundle`, which always uses `ca-bundle.crt` |
| `resources` | 100m / 128Mi, limit 256Mi | Resources of the bridge container |
| `networkPolicy.enabled`, `name` | `true`, `""` | Ingress NetworkPolicy (empty name: `allow-eso-to-<name>`): only the External Secrets core controller can reach `bw serve` |
| `networkPolicy.controllerNamespace`, `controllerPodLabels` | `external-secrets`, `app.kubernetes.io/name: external-secrets` | Namespace and labels of the core controller pods |
| `stores.enabled`, `apiVersion` | `true`, `external-secrets.io/v1` | Render the webhook stores of the list, and their API version |
| `stores.refreshInterval` | `60` | Revalidation period of the stores in seconds. `0` leaves it out of the spec |
| `stores.conditions` | `[]` | `spec.conditions` of every store: the namespaces allowed to use it (`namespaceSelector`, `namespaces`, `namespaceRegexes`). Empty: every namespace |
| `stores.list[].name`, `enabled` | see below | Name of the `ClusterSecretStore` (cluster scoped), and its switch |
| `stores.list[].path` | see below | Path of the `bw serve` endpoint: the URL is `http://<serviceName>.<namespace>.svc:<port><path>` |
| `stores.list[].jsonPath` | see below | JSONPath of the value in the answer. Empty: `result: {}`, the raw body of the answer |
| `stores.list[].headers` | `Content-Type: application/json` | HTTP headers of the request (optional) |
| `stores.list[].conditions` | `[]` | Conditions of this store, used instead of `stores.conditions` (not merged). Empty: `stores.conditions` |

The CA sources are mutually exclusive: the chart fails when more than one of `ca.certificate`, `ca.injectTrustedBundle`
and `ca.configMap` is set. The selected bundle is given to the CLI with `NODE_EXTRA_CA_CERTS`.

The default list of stores:

| Store | Path | Result |
| --- | --- | --- |
| `bitwarden-login` | `/object/item/{{ .remoteRef.key }}` | `$.data.login.{{ .remoteRef.property }}` (`username`, `password`, `totp`...) |
| `bitwarden-fields` | `/object/item/{{ .remoteRef.key }}` | `$.data.fields[?@.name=="{{ .remoteRef.property }}"].value` (name of a custom field) |
| `bitwarden-notes` | `/object/item/{{ .remoteRef.key }}` | `$.data.notes` |
| `bitwarden-attachments` | `/object/attachment/{{ .remoteRef.property }}?itemid={{ .remoteRef.key }}` | raw content of the attachment (`remoteRef.property`: id of the attachment) |

The `{{ .remoteRef.* }}` expressions are rendered as they are: they are read by External Secrets, not by Helm. Other
endpoints of `bw serve` are read by adding an entry to the list.

### Sub-charts

`project` (namespace of the bridge) is the STARTX basic chart, see its own documentation.

## Why a bridge

Vaultwarden implements the client API of the Bitwarden Password Manager. The native Bitwarden provider of External
Secrets targets Bitwarden Secrets Manager, another product with its own API, which Vaultwarden does not provide. For the
same reason the official Bitwarden operator (`sm-operator`) does not apply: it only serves Bitwarden Secrets Manager.
The bridge is the approach documented by External Secrets for the Password Manager: the Bitwarden CLI runs `bw serve`,
and webhook stores read the items through it.

`bw serve` has no authentication, and the traffic between External Secrets and the bridge is plain HTTP inside the
cluster. The NetworkPolicy of the bridge only lets the core controller in: keep `bitwarden.networkPolicy.enabled`.

## Network policies

Two policies are involved, owned by two charts:

- **Ingress of the bridge**, owned by this chart: the NetworkPolicy `allow-eso-to-<name>` lets only the pods labelled
  `bitwarden.networkPolicy.controllerPodLabels` of the `controllerNamespace` namespace reach the port of `bw serve`.
- **Egress of the External Secrets core controller**, owned by
  [cluster-externalsecrets](https://helm-repository.readthedocs.io/en/latest/charts/cluster-externalsecrets): the
  operator renders the `controllerConfig.networkPolicies` of the `ExternalSecretsConfig` named `cluster` as
  NetworkPolicies prefixed with `eso-user-` in the `external-secrets` namespace. This chart never creates or changes the
  `ExternalSecretsConfig`.

The default spec of cluster-externalsecrets allows any egress of the core controller (`egress: [{}]`), which already
lets it reach the bridge: there is nothing to add. When that egress is narrowed, declare the rule to the bridge in the
values of cluster-externalsecrets, next to the other rules (DNS, API server, other providers). The rule to the bridge,
with the default names of this chart (the other rules are not shown):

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

## Procedures

### Deploy the bridge

1. Create a dedicated account in the vault and its personal API key (account settings of the web vault). The items
   External Secrets has to read must be visible to this account: in its personal vault, or in a collection of an
   organization it belongs to.
2. Create the namespace (`project.enabled`) and the secret zero in it (see below).
3. Deploy the bridge, with `bitwarden.build.enabled` or your own image in `bitwarden.image`, and the CA of the vault in
   `bitwarden.ca` when its certificate is not signed by a public CA.
4. Check that the stores are `Valid`, then reference them in an `ExternalSecret` (see [Read an item](#read-an-item)).

### Bridge image

There is no official image of the Bitwarden CLI: Bitwarden publishes the CLI as an npm package and native binaries,
not as a container image, and the chart sets no default image. Whatever its origin, the image must provide the `bw`
command, `/bin/sh` (entrypoint) and `curl` (liveness probe), and a CLI version supported by the vault (Vaultwarden
1.37.4 or later needs a Bitwarden CLI 2026.8.0 or later).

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
oc create secret generic bitwarden-cli -n default-bitwarden --from-env-file=bitwarden-cli.env
rm -f bitwarden-cli.env
```

The entrypoint of the bridge runs `bw config server`, `bw logout`, `bw config server` again, `bw login --apikey`,
`bw unlock --passwordenv`, then `bw serve`. The logout is needed because a restart of the container (not of the pod)
keeps the `/tmp` volume and the logged in state of the CLI: without it, `bw config server` and `bw login` fail and the
container loops in `CrashLoopBackOff`. The first `bw config server`, allowed to fail while the CLI is still logged in,
makes sure the CLI never calls the default Bitwarden server. The script never prints the variables, so the logs hold
no secret. `bw serve` ignores `SIGTERM`, so the pod has a short `terminationGracePeriodSeconds` (5) to stop quickly.

### Order of creation

1. External Secrets (cluster-externalsecrets): operator, then `ExternalSecretsConfig`. The stores need the
   `ClusterSecretStore` CRD and the External Secrets webhook.
2. The namespace of the bridge (`project.enabled`, or an existing namespace in `bitwarden.namespace`).
3. The secret zero in that namespace.
4. The bridge and its stores (this chart).

A store created before the bridge answers stays in error (`InvalidProviderConfig`) until it is validated again. Two
mechanisms avoid it:

- the Argo CD sync waves create the stores (20) after the Deployment and the Service of the bridge (10);
- `bitwarden.stores.refreshInterval` (60 seconds) makes External Secrets validate the stores again on its own, for
  instance after a restart of the bridge or a manual `helm install` of every object at once.

The Deployment of the bridge starts together with the first in-cluster build, with helm as with Argo CD (which does not
wait for the build), and stays in `ImagePullBackOff` until the image exists (1 to 2 minutes), then starts on its own.
This is expected. With helm, the stores created meanwhile are retried by External Secrets with a growing delay: in the
tests they became `Valid` about 4 minutes after the install, 2 minutes after the bridge was ready. With Argo CD, the
sync waves create them once the bridge is healthy.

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
oc get clustersecretstore bitwarden-login bitwarden-fields bitwarden-notes bitwarden-attachments
oc get externalsecret myapp-db -n myapp
```

Check the `deletionPolicy` of the `ExternalSecret` objects before any change of the bridge or of its vault account.
The webhook provider treats an HTTP 404 of the bridge (an item no longer visible to its account) as a deleted secret:
with `deletionPolicy: Delete` or `Merge`, the data of the Secret is removed. `Retain`, the default, keeps the Secret.

### Restrict the stores to some namespaces

By default every namespace can use the stores. `bitwarden.stores.conditions` restricts every store of the bridge, and
`bitwarden.stores.list[].conditions` one store, in place of `stores.conditions`. The list is rendered as it is in the
`spec.conditions` of the `ClusterSecretStore`: a namespace is allowed when it matches one of its entries
(`namespaceSelector`, `namespaces` or `namespaceRegexes`). Elsewhere the `ExternalSecret` fails with
`denied by spec.condition` and no Secret is created.

For instance, stores reserved to the namespaces of a zone, labelled `zone: zone-a`:

```yaml
bitwarden:
  stores:
    conditions:
      - namespaceSelector:
          matchLabels:
            zone: zone-a
```

The conditions only apply to these stores. A `SecretStore` or a webhook generator created in a namespace can still
reach the bridge, as the calls come from the External Secrets controller: keep the right to create them, and to label
namespaces, to the platform administrators.

### Bridge update

The Deployment references the image by its tag (`bitwarden.build.cliVersion`), without any ImageStream trigger: a new
build on the same tag does not redeploy the bridge. Change `cliVersion` to build a new CLI version and roll it out.

The pod template carries the `checksum/entrypoint` annotation, and `checksum/ca` with `bitwarden.ca.certificate`: a
`helm upgrade` that changes the entrypoint, the port or the inline CA restarts the bridge. The chart cannot see the
content of the trusted bundle or of an existing ConfigMap: after a CA change there, restart the bridge with
`oc rollout restart deployment/<bitwarden.name>`.

The bridge keeps a single `bw` session, so its Deployment uses the `Recreate` strategy. During a redeployment the
stores are not `Valid` for 30 to 40 seconds, then recover on their own with `refreshInterval`. The Secrets already
synchronized stay in place: a bridge that does not answer is a connection error for External Secrets, which keeps the
Secret and retries.

### Adopting an existing bridge

The chart can take over a bridge deployed by hand (or by an earlier chart) without recreating any Secret produced by
External Secrets. Adopt External Secrets itself first with cluster-externalsecrets (see its README), then the bridge,
in a quiet period.

Values reproducing the existing objects. Every name is configurable so that the chart renders the existing objects
instead of new ones:

| Existing object | Value |
| --- | --- |
| Namespace | `bitwarden.namespace`, with `project.enabled: false` when the namespace already exists |
| Deployment | `bitwarden.name`. The selector of the chart is `app.kubernetes.io/name: <bitwarden.name>`: it must match the existing selector, which is immutable |
| Service and port | `bitwarden.serviceName`, `bitwarden.port` |
| Entrypoint ConfigMap | `bitwarden.entrypointConfigMap` |
| Secret zero | `bitwarden.secretName` (kept as it is, never rendered) |
| NetworkPolicy | `bitwarden.networkPolicy.name`, `controllerNamespace`, `controllerPodLabels` |
| Image and resources | `bitwarden.image` (the image in place), `bitwarden.resources` |
| CA | `bitwarden.ca.configMap` only if the bridge mounts one; ConfigMaps owned by other operators must not be adopted. Nothing when the CA is built into the image |
| Stores | `bitwarden.stores.list`: one entry per existing store, with its exact name, path, `jsonPath` (empty for `result: {}`) and `headers` (left out when the store has none); `bitwarden.stores.refreshInterval: 0` when the existing stores have no `refreshInterval` |

For instance, for a bridge named `bitwarden-cli` in a `bitwarden-cli` namespace, with a login store, a notes store and
an attachments store:

```yaml
project:
  enabled: false
bitwarden:
  enabled: true
  name: bitwarden-cli
  namespace: bitwarden-cli
  image: registry.example.com/tools/bitwarden-cli:2026.10.1
  secretName: bitwarden-cli
  port: 8087
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      memory: 512Mi
  stores:
    enabled: true
    refreshInterval: 0
    list:
      - name: vault-login
        enabled: true
        path: "/object/item/{{ .remoteRef.key }}"
        jsonPath: "$.data.login.{{ .remoteRef.property }}"
        headers:
          Content-Type: application/json
      - name: vault-notes
        enabled: true
        path: "/object/item/{{ .remoteRef.key }}"
        jsonPath: "$.data.notes"
        headers:
          Content-Type: application/json
      - name: vault-attachments
        enabled: true
        path: "/object/attachment/{{ .remoteRef.property }}?itemid={{ .remoteRef.key }}"
        jsonPath: ""
```

What changes, and what does not:

- the NetworkPolicy, the Service and the stores keep their spec: the diff only shows metadata (the labels and
  annotations of the chart, the sync waves and the Argo CD tracking annotation);
- the chart applies its own entrypoint, environment, termination grace period and `checksum/entrypoint` annotation,
  so the adoption restarts the bridge once (`Recreate`). The old pod stops with its own grace period, and `bw serve`
  ignores `SIGTERM`: with the default 30 seconds of a Deployment written by hand, the bridge is unavailable for about
  65 to 70 seconds (about 33 seconds to stop the old pod, 35 seconds to start the new one). The next restarts use the
  5 seconds of the chart. Meanwhile the `ExternalSecret` objects that refresh fail with `SecretSyncedError` (a
  connection error, not a 404) and recover on their own once the bridge is ready. The Secrets are not touched: same
  UID, creation timestamp and content. Adopt the bridge in a quiet period, and keep the `ExternalSecret` objects in
  `deletionPolicy: Retain`;
- the `ExternalSecretsConfig` is not touched: with a narrowed egress, the rule to the bridge must already be in the
  values of cluster-externalsecrets (see [Network policies](#network-policies)).

When the stores were adopted by cluster-externalsecrets (`externalsecrets_stores.list`), move them in two steps so that
no Application deletes them: remove them from the values of cluster-externalsecrets and sync it without prune (the
stores stay in place), then sync this chart, which takes them over. Between the two syncs, the cluster-externalsecrets
Application shows the stores as `requires pruning` and Argo CD raises a `SharedResourceWarning` once the Application of
this chart exists: this is expected and ends with the sync of this chart. Never sync the cluster-externalsecrets
Application with prune before that sync, it would delete the stores. Or keep the stores in cluster-externalsecrets and
set `bitwarden.stores.enabled: false` here. A store must never be rendered by two Applications.

Argo CD Applications for the adoption differ from the examples of [Deploy with ArgoCD](#deploy-with-argocd), which are
meant for a new installation:

- `syncOptions`: `ServerSideApply=true` (objects created with `oc create` or `oc apply` by hand have no
  `last-applied-configuration` from Argo CD), `RespectIgnoreDifferences=true` and `SkipDryRunOnMissingResource=true`;
- no `resources-finalizer.argocd.argoproj.io` finalizer: deleting the Application then leaves every object in place,
  which is the rollback;
- no automated sync and no prune during the adoption. Read the diff, sync by hand, and wait for `Synced` and `Healthy`.
  Once the adoption is validated, switch to `automated` with `selfHeal: true` and `prune: false`.

Before the sync, read the diff of the Application: stop if a line of the spec of the Service, the NetworkPolicy or a
store changes, and fix the values first. The Deployment and the entrypoint ConfigMap are expected to change. To prove
that no Secret was recreated, compare the list before and after the sync:

```bash
oc get secret -A -o jsonpath='{range .items[?(@.metadata.ownerReferences[0].kind=="ExternalSecret")]}{.metadata.namespace}/{.metadata.name} {.metadata.uid} {.metadata.creationTimestamp}{"\n"}{end}' | sort > secrets-before.txt
```

With helm alone, `helm install` refuses an existing object that does not carry the `meta.helm.sh/release-name` and
`meta.helm.sh/release-namespace` annotations and the `app.kubernetes.io/managed-by: Helm` label: add them to the
existing objects first.

### Uninstall

Delete first the `ExternalSecret` objects that use the stores (or accept that they stop refreshing: with the default
`deletionPolicy: Retain` their Secrets stay), then remove the releases:

```bash
helm uninstall cluster-bitwarden-app
helm uninstall cluster-bitwarden-project
```

1. App: the stores, the Deployment, the Service, the NetworkPolicy, the ConfigMaps, the BuildConfig and the ImageStream
   are deleted.
2. Project: the namespace is deleted, with the secret zero. With an existing namespace (`project.enabled: false`),
   delete the secret zero by hand.

The `ExternalSecretsConfig` and its egress rules are left as they are: remove a rule dedicated to the bridge from the
values of cluster-externalsecrets.

## Deploy with ArgoCD

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-bitwarden/examples/argocd/
oc apply -k .
```

### Applications

The `examples/argocd` folder holds the AppProject and the two Applications (project, app) of the standard pattern, both
with `values-startx.yaml`.

| Application                 | Wave   | Enabled flags                                   | Destination         |
| --------------------------- | ------ | ----------------------------------------------- | ------------------- |
| `cluster-bitwarden-project` | `"1"`  | `project.enabled: true`, `bitwarden.enabled: false` | `default-bitwarden` |
| `cluster-bitwarden-app`     | `"10"` | `bitwarden.enabled: true`, `project.enabled: false` | `default-bitwarden` |

The Helm sources use the range `targetRevision: 21.3.x`: pin an exact version in production. The `-app` Application
carries the `resources-finalizer.argocd.argoproj.io` finalizer, the `-project` Application has none and creates the
namespace (`CreateNamespace=true`). External Secrets (cluster-externalsecrets) must be deployed, and the secret zero
must exist in `default-bitwarden`, before `cluster-bitwarden-app` can sync. To take over a bridge deployed by hand, see
[Adopting an existing bridge](#adopting-an-existing-bridge). Delete the Applications in reverse order (`-app`, then
`-project`).

## History

| Release  | Date       | Description                                            |
| -------- | ---------- | ------------------------------------------------------ |
| 21.3.419 | 2026-11-30 | Initial chart creation |
| 21.3.425 | 2026-12-01 | publish stable update for the full repository |
| 21.3.428 | 2026-12-10 | webhook stores can be restricted to some namespaces: stores.conditions and list[].conditions (empty by default) |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
