# ![cluster-auth](https://helm-repository.readthedocs.io/en/latest/img/cluster-auth.svg "Cluster Chart : Auth") Cluster Chart : Auth
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--auth-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+auth+startx)

This helm chart is used to configure Auth at the cluster level.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like auth.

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
helm show chart startx/cluster-auth
```

### 4. Install this chart

```bash
helm install cluster-auth startx/cluster-auth
```

## Default values

Complete configuration of the OCP authentification with the following characteristics :

- 3 auth templates in **openshift-config**
  - 1 template login set to **default-login**
  - 1 template errors set to **default-errors**
  - 1 template providers set to **default-providers**
- no auth backend (`auth.authBackend` is empty, and `auth.enabled` is `false` : nothing is rendered until you enable it)

```bash
# base configuration running default configuration
helm install cluster-auth startx/cluster-auth
```

## Values files

- **startx** : Startx auth cluster wide service configuration using startx group (dev, devops and ops) (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-startx.yaml))
  - 3 auth templates in **openshift-config**
    - 1 template login set to **startx-login**
    - 1 template errors set to **startx-errors**
    - 1 template providers set to **startx-providers**
  - 1 auth backend set to **htpasswd** named **startx-htpasswd**, using the Secret **startx-htpasswd-htpasswd-auth** that you create apart (`existingSecret: true`, see [Htpasswd users](#htpasswd-users)) : the file holds no user

```bash
helm install cluster-auth startx/cluster-auth -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-startx.yaml
```

- **startx-mg** : Startx gitops cluster wide service configuration using startx group (dev, devops and ops) (see [values-mg.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-mg.yaml))

```bash
helm install cluster-auth startx/cluster-auth -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-mg.yaml
```

### Other values files

The counts after `differ on` are the dotted leaf keys whose value differs from `values-startx.yaml`, or that only one of the two files has, grouped by top-level key. Values files without a detailed section above (each one is a complete set of values for `helm install cluster-auth startx/cluster-auth -f <file>`) :

- [values-example.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-example.yaml) : generic example, 1 htpasswd backend **example-htpasswd** from an existing Secret and the default templates
- [values-cdf-poc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-cdf-poc.yaml) : against `values-startx.yaml`: differ on 17 keys, by top-level key: `auth` (14), `context` (3)
- [values-chd-d1.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-chd-d1.yaml) : against `values-startx.yaml`: differ on 14 keys, by top-level key: `auth` (11), `context` (3)
- [values-devoteam.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-devoteam.yaml) : against `values-startx.yaml`: differ on 9 keys, by top-level key: `auth` (8), `context` (1)
- [values-lahsc.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-lahsc.yaml) : against `values-startx.yaml`: differ on 12 keys, by top-level key: `auth` (11), `context` (1)
- [values-odhf-d1.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-odhf-d1.yaml) : against `values-startx.yaml`: differ on 14 keys, by top-level key: `auth` (11), `context` (3)
- [values-prgmk.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-prgmk.yaml) : against `values-startx.yaml`: differ on 22 keys, by top-level key: `auth` (20), `context` (2)
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-startx_noinfra.yaml) : context `startx/default/infra`; same values as `values-startx.yaml`
- [values-ubisoft.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-auth/values-ubisoft.yaml) : against `values-startx.yaml`: differ on 13 keys, by top-level key: `auth` (11), `context` (2)

## Deploy with ArgoCD

### Deploy via ArgoCD Application

`cluster-auth` is a configuration-only chart (no operator, no dedicated namespace). It configures the cluster `OAuth` CR and related secrets in `openshift-config`. `auth.namespace` sets the namespace of those Secrets and ConfigMaps; it does not apply to the `OAuth` resource, which is cluster scoped and rendered without a namespace. A single Application is sufficient:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-auth/examples/argocd/
oc apply -k .
```

The automated sync policy keeps the `OAuth` configuration aligned with the chart values.

With `manageSubresource: true` (used by `values-startx_noinfra.yaml`) the chart also writes the Secrets the
OpenShift authentication operator copies into `openshift-authentication` (`v4-0-config-user-idp-N-file-data`,
`v4-0-config-user-template-*`). The operator rewrites them after each sync, so the example Application declares
an `ignoreDifferences` on those Secrets : without it they show as permanently OutOfSync.

### Let another owner manage OAuth/cluster

A cluster has exactly one `OAuth/cluster` resource. When another chart or tool owns it (the consumer only references the
htpasswd and template Secrets of this chart), set `auth.oauth.enabled: false` in the values of the Application: the
`OAuth` resource is not rendered, while the Secrets and ConfigMaps of `auth.authBackend` and `auth.templates` still are.
The default is `true`, which keeps the current behaviour.

## Htpasswd users

The htpasswd file of a backend is a credential. The values files of this chart carry **no** user and no password : each
htpasswd backend sets `existingSecret: true`, so the chart renders no Secret and the `OAuth` resource references the Secret
`<name>-htpasswd-auth` (key `htpasswd`) in the namespace `openshift-config`, the only namespace that OpenShift reads the htpasswd file from (`auth.namespace` must be `openshift-config` with `existingSecret`, the render fails otherwise). Create it apart :

```bash
# generate the file with bcrypt hashes (one line per user, the password is asked, never put it on the command line)
htpasswd -c -B ./users.htpasswd <user>
htpasswd -B ./users.htpasswd <another-user>
oc create secret generic <name>-htpasswd-auth --from-file=htpasswd=./users.htpasswd -n openshift-config
```

Until the Secret exists the authentication operator reports the identity provider as degraded and no user of this backend
can log in ; whether the other identity providers keep working is not verified. `existingSecret` does not combine with `htpasswdContent`,
`externalSecret` or `manageSubresource` (the sub-resource copies the content of the Secret, which the chart cannot read) :
the render fails with a message naming the backend. To get the file from a secret store instead, use `externalSecret` (next
section). Putting the content in `htpasswdContent` still works, but it is kept in clear in the Helm release and in the ArgoCD
manifests : the chart prints a warning in its notes. Prefer `externalSecret` (next section): the file then comes from your secret store and is not typed on a workstation. Who can write this Secret decides who logs in with the users of the file: audit it in `openshift-config`.

### Upgrade a cluster installed with a previous version (breaking for ten values files)

The values files `values-startx`, `values-startx_noinfra`, `values-cdf-poc`, `values-chd-d1`, `values-devoteam`,
`values-lahsc`, `values-mg`, `values-odhf-d1`, `values-prgmk` and `values-ubisoft` used to hold htpasswd users, and the
chart rendered the Secret `<name>-htpasswd-auth` in `openshift-config` from them (and, with `manageSubresource`, which
`values-startx` and `values-startx_noinfra` set, a copy `v4-0-config-user-idp-<N>-file-data` in `openshift-authentication`).
These Secrets are **no longer rendered** : a `helm upgrade`, or an ArgoCD sync with prune, deletes them and the htpasswd
logins of the cluster stop at once. The old passwords and hashes were public : rotate them. The old values stay in the git
history and in every published package (stable and release-21), and the hashes are cheap to crack, so rotate even the
passwords that were never written down.

**Step 1 is done on every cluster before the release reaches `stable` or the `21.3.x` index.** `values-app-cluster-auth.yaml`
of cluster-argocd tracks `stable`, and the example Application tracks `21.3.x`: a cluster that runs one of them receives the
new version with the release, not when its administrator chooses. The shipped Applications sync automatically with prune and
self-heal, and while the old version is the desired state, self-heal writes the old Secret back: the order below is the order
to follow.

**Never roll back past this change**, in Helm or in Argo CD: a rollback to an earlier revision writes the old Secret back, with
its old content.

Prerequisites: `oc`, logged in as a cluster administrator; `htpasswd` (package `httpd-tools`); `bash` (the `cmp` line of step 5
uses process substitution).

Run the steps for each htpasswd backend (`values-cdf-poc.yaml` has two). `<N>` is the position of the backend in
`auth.authBackend`, counting every type of backend, from 0. When the values file sets `manageSubresource`, the copy
`v4-0-config-user-idp-<N>-file-data` in `openshift-authentication` leaves the render at step 2 too: its step 1 is done together
with the Secret's, before step 2, and its steps 3 and 4 in the same window as the Secret's, with `-n openshift-authentication`.
`./users.htpasswd` is deleted only after both.

Step 1 sets `Prune=false,Delete=false`, not only `Prune=false`: the Application has the resources finalizer, so deleting or
recreating it deletes the objects it tracks unless they carry `Delete=false`.

**This procedure has not been run on a cluster** : it relies on the documented `helm.sh/resource-policy` annotation of Helm,
on the `Prune` and `Delete` sync options of Argo CD, and on `oc set data`. Run it first on a cluster that can afford a failed
login, and check each step as written.

1. Protect the Secret, and check the two keys by name. Do not print the annotations: `kubectl.kubernetes.io/last-applied-configuration`
   holds the old hashes. Do the same for the copy, when the values file sets `manageSubresource`, with its own name and
   `-n openshift-authentication`.

   ```bash
   oc annotate secret <name>-htpasswd-auth -n openshift-config \
     helm.sh/resource-policy=keep argocd.argoproj.io/sync-options=Prune=false,Delete=false
   oc get secret <name>-htpasswd-auth -n openshift-config \
     -o jsonpath='{.metadata.annotations.helm\.sh/resource-policy}{"\n"}{.metadata.annotations.argocd\.argoproj\.io/sync-options}{"\n"}'
   # prints keep, then Prune=false,Delete=false
   oc annotate secret v4-0-config-user-idp-<N>-file-data -n openshift-authentication \
     helm.sh/resource-policy=keep argocd.argoproj.io/sync-options=Prune=false,Delete=false
   oc get secret v4-0-config-user-idp-<N>-file-data -n openshift-authentication \
     -o jsonpath='{.metadata.annotations.helm\.sh/resource-policy}{"\n"}{.metadata.annotations.argocd\.argoproj\.io/sync-options}{"\n"}'
   # prints keep, then Prune=false,Delete=false
   ```

2. Upgrade or sync to the new version. The Secret and the copy leave the desired state and stay, with the protection of step 1.
   Until step 3 the Application shows them as OutOfSync ("requires pruning"): this is expected. Do not sync with force or replace
   in between.

3. Remove what ties each Secret to the old release and to its old content. Keep the two keys of step 1. A key that is not set is
   ignored: it is not an error.

   ```bash
   oc annotate secret <name>-htpasswd-auth -n openshift-config \
     argocd.argoproj.io/tracking-id- meta.helm.sh/release-name- meta.helm.sh/release-namespace- \
     kubectl.kubernetes.io/last-applied-configuration-
   oc label secret <name>-htpasswd-auth -n openshift-config app.kubernetes.io/managed-by- app.kubernetes.io/instance-
   oc annotate secret v4-0-config-user-idp-<N>-file-data -n openshift-authentication \
     argocd.argoproj.io/tracking-id- meta.helm.sh/release-name- meta.helm.sh/release-namespace- \
     kubectl.kubernetes.io/last-applied-configuration-
   oc label secret v4-0-config-user-idp-<N>-file-data -n openshift-authentication app.kubernetes.io/managed-by- app.kubernetes.io/instance-
   ```

4. Replace the content with the new users. `htpasswd` asks for each password, which is never typed on the command line, and
   `oc set data` reads the file. Between steps 2 and 4 the Secret and the copy keep their old content, so the old passwords
   still work until step 4: do steps 3 to 5 in one maintenance window.

   ```bash
   htpasswd -c -B ./users.htpasswd <user>
   htpasswd -B ./users.htpasswd <another-user>
   oc set data secret/<name>-htpasswd-auth -n openshift-config --from-file=htpasswd=./users.htpasswd
   oc set data secret/v4-0-config-user-idp-<N>-file-data -n openshift-authentication --from-file=htpasswd=./users.htpasswd
   ```

5. Check the content without printing it, then delete the local file. The copy is checked the same way, with its own name.

   ```bash
   cmp -s <(oc get secret <name>-htpasswd-auth -n openshift-config -o jsonpath='{.data.htpasswd}' | base64 -d) ./users.htpasswd \
     && echo "the Secret holds the new file" || echo "the Secret does not hold the new file"
   cmp -s <(oc get secret v4-0-config-user-idp-<N>-file-data -n openshift-authentication -o jsonpath='{.data.htpasswd}' | base64 -d) \
     ./users.htpasswd && echo "the copy holds the new file" || echo "the copy does not hold the new file"
   cut -d: -f1 ./users.htpasswd
   rm ./users.htpasswd
   ```

   The `cut` line prints the user names only. Every user has a new password; keep the names that RBAC binds, such as `admin`
   (cluster-rbac binds `admin` to cluster-admin).

6. Log in with a user of the new file. A user of the old file, with the old password, must fail.

## External secrets

The secret of each identity provider can come from an external store (Vault,
AWS Secrets Manager...) through the [External Secrets Operator](https://external-secrets.io)
instead of the chart values. With `externalSecret.enabled: true` on a backend,
the chart renders an `ExternalSecret` producing the very same Secret (name,
namespace, key), so the `OAuth` configuration that references it is unchanged.
Without `externalSecret`, the chart keeps rendering the Secret from the values.

| Backend type | Secret produced (openshift-config) | Required key |
| ------------ | ---------------------------------- | ------------ |
| `htpasswd`   | `<name>-htpasswd-auth`             | `htpasswd`   |
| `ldap`       | `<name>-ldap-auth`                 | `bindPassword` |
| `oidc`       | `<name>-oidc-auth`                 | `clientSecret` |

```yaml
externalSecretDefaults:
  secretStoreRef:
    name: vault-backend
    kind: ClusterSecretStore
auth:
  enabled: true
  authBackend:
    - name: corp-ldap
      type: ldap
      ldapURL: "ldaps://ldap.example.com/ou=users,dc=example,dc=com?uid"
      ldapBindDN: "cn=svc-ocp,ou=services,dc=example,dc=com"
      externalSecret:
        enabled: true
        remoteRefs:
          bindPassword:
            key: ocp/auth/corp-ldap
            property: bindPassword
```

An `externalSecret` block accepts `secretStoreRef` and `refreshInterval`
(defaults: `externalSecretDefaults`), `remoteRefs` (map of secret key to ESO
`remoteRef`) and the raw ESO fields `data`, `dataFrom` and `template`. Rendering
fails when no store is set or when the required key is not provided.
`manageSubresource` cannot be combined with `externalSecret`.

## History

| Release  | Date       | Description                                                                                                                                             |
| -------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 16.19.59 | 2024-12-09 | Align all chart to the 16.19.59 release |
| 17.14.90 | 2025-04-30 | Publish stable release for 4.17 version |
| 18.11.72 | 2025-11-27 | improve with devoteam logo |
| 18.23.0 | 2026-02-28 | Start 4.19 branch |
| 19.23.17 | 2026-03-02 | Align all dependencies to chart v19.23.11 |
| 20.14.15 | 2026-03-02 | Update all chrat to OCP version 4.20.14 |
| 21.3.0 | 2026-03-02 | Update all chart to OCP version 4.21.3 |
| 21.3.12 | 2026-06-18 | Improve cluster-auth options |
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
| 21.3.508 | 2026-12-22 | BREAKING: htpasswd users and hashes are no longer shipped and the htpasswd Secret is no longer rendered; do step 1 of the README upgrade procedure before upgrading, or htpasswd logins stop; each backend sets existingSecret |
