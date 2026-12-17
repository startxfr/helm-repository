# ![cluster-kargo](https://helm-repository.readthedocs.io/en/latest/img/cluster-kargo.svg "Cluster Chart : Kargo") Cluster Chart : Kargo
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--kargo-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+kargo+startx)

This helm chart is used to deploy Kargo tool used to manage and automate the promotion of stage lifecycle using GitOps principles.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

### Secret of the admin account

The chart ships **no admin password hash and no token signing key**. The Kargo API reads both from an existing `Secret`
(`kargo.api.secret.name`, default `kargo-api-admin`), which you create in the namespace of the release before the API starts
(the pod waits for it). Never put these values in Git, in a values file or in an ArgoCD `Application`:

```bash
read -rs -p 'Admin password: ' PASS; echo                      # typed here, so never in the shell history; keep it in your password manager
HASH=$(printf '%s' "$PASS" | htpasswd -niBC 10 "" | tr -d ':\n') # bcrypt hash of that password
KEY=$(openssl rand -base64 48 | tr -d '=+/' | head -c 32)       # key that signs the admin tokens
oc create secret generic kargo-api-admin -n <namespace> \
  --from-file=ADMIN_ACCOUNT_PASSWORD_HASH=<(printf '%s' "$HASH") \
  --from-file=ADMIN_ACCOUNT_TOKEN_SIGNING_KEY=<(printf '%s' "$KEY")
unset PASS HASH KEY
```

The values are read from variables and passed through `<(...)`, so they appear neither in the shell history nor in the argument list of `oc`.

For real users configure OIDC (`kargo.api.oidc`) and disable the admin account (`kargo.api.adminAccount.enabled: false`) once it works.
With the Helm CLI you can instead set `kargo.api.secret.name: ""` and pass `kargo.api.adminAccount.passwordHash` and
`kargo.api.adminAccount.tokenSigningKey` on the command line (`--set ...="$HASH"` from variables read as above, never in a file kept in Git): the upstream chart then
builds the Secret and stops with an error when one of the two values is missing.

### Upgrading a Kargo deployed with an earlier version

Earlier packages shipped a fixed admin password hash (whose password was written next to it) and a fixed token signing key, both
public. A Kargo installed with them can be logged into as admin and can have its admin tokens forged: treat it as exposed.

Until the upgrade the old admin password and the old tokens still work: either upgrade right after creating the Secret, or first
disable the admin account (`kargo.api.adminAccount.enabled: false`) on the running version.

1. Create the Secret `kargo-api-admin` as above, with a new password hash and a new signing key.
2. Upgrade to this version. The chart stops creating the Secret `kargo-api`, and the API restarts on the new one.
3. Every token signed with the old key is now refused, and the old password no longer works. Check who used the admin account (audit
   logs of the API, `oc logs deploy/kargo-api`) and rotate anything the admin account could reach.

Packages already published keep their old values (they are immutable): do not install an earlier version of this chart.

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
helm show chart startx/cluster-kargo
```

### 4. Install this chart

```bash
helm install cluster-kargo startx/cluster-kargo
```

## Default values

Complete deployment of a project with the following characteristics :

!!! todo
    Complete this section

```bash
# base configuration running default configuration
helm install cluster-kargo startx/cluster-kargo
```

## Values files

- **startx** : Kargo chart (see [values.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kargo/values-startx.yaml))

```bash
helm install cluster-kargo startx/cluster-kargo -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kargo/values-startx.yaml
```

### Other values files

Values files without a detailed section above (each one is a complete set of values for `helm install cluster-kargo startx/cluster-kargo -f <file>`) :

- [values-demo.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kargo/values-demo.yaml) : context `startx/default/infra`; against `values-startx.yaml`: differ on 6 keys, by top-level key: `context` (2), `kargo` (2), `project` (2)
- [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-kargo/values-startx_noinfra.yaml) : context `startx/default/infra`; same values as `values-startx.yaml`

## Deploy with ArgoCD

The Secret `kargo-api-admin` is a prerequisite (see "Secret of the admin account"): create it in `kargo-system` once the
namespace exists (after the project wave), outside Git. The API pod stays pending until it exists, then starts without a new sync.

### AppProject

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-kargo/examples/argocd/
oc apply -k .
```

### Applications

## History

| Release  | Date       | Description                                                                                    |
| -------- | ---------- | ---------------------------------------------------------------------------------------------- |
| 21.3.5  | 2026-04-10 | Create chart cluster-kargo from cluster-ptp                                                     |
| 21.3.12 | 2026-06-18 | Upgrade Kargo to v1.10.7 and add ArgoCD examples |
| 21.3.13 | 2026-06-18 | Improve cluster-kargo options |
| 21.3.278 | 2026-08-14 | add centigpu |
| 21.3.300 | 2026-10-21 | Add new charts and align all to this release |
| 21.3.309 | 2026-10-27 | Adding new charts perconna and align all to v21.3.309 |
| 21.3.321 | 2026-11-05 | Adding external secret management |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support |
| 21.3.377 | 2026-11-19 | full repository release: aligned pins, ArgoCD source fix, schemas and docs |
| 21.3.379 | 2026-11-19 | conventions wave: spelling, READMEs, ArgoCD examples and values-app, oauth switch |
| 21.3.389 | 2026-11-20 | full repository release: HTTPS dependency URLs, dependency-ordered release, schema guard, docs and examples |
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
| 21.3.472 | 2026-12-12 | Security: no default admin password hash nor token signing key, use the existing Secret kargo-api-admin and rotate the credentials of any Kargo deployed with earlier defaults |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
