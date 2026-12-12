# helm-repository - CLAUDE.md

**Language**: English only. Never French in code, comments, commits, or docs.

## Overview

`github.com/startxfr/helm-repository` — Helm chart repository for Openshift/Kubernetes. Three remotes: `origin` (GitHub), `gitlab` (GitLab), `monaco` (AWS CodeCommit).

| Prefix      | Role                                                                            |
| ----------- | ------------------------------------------------------------------------------- |
| `chaos-*`   | Chaos testing tools (cerberus, kraken, pipeline, litmus, mesh, monkey) + umbrella `chaos` |
| `cluster-*` | Cluster-level configuration via Openshift operators                             |
| `example-*` | Demo / tutorial deployments                                                     |
| `operator`  | Generic operator subscription chart                                             |
| `project`   | Base chart: namespace + RBAC + NetworkPolicy + Quotas + LimitRange              |
| `sxapi`     | Micro-service deployment based on the sxapi nodejs engine                       |
| `unifai`    | UnifAI platform: installs the UnifAI operator + one `UnifaiStack` (standalone docs and icon) |

## Chart structure

```
charts/<name>/
  Chart.yaml · values.yaml · values.schema.json · README.md · .helmignore
  templates/_helpers.tpl · _startx.tpl · NOTES.txt · *.yaml
```

**Chart.yaml rules**: `type: application`; `version` aligned to OCP (`MAJOR.MINOR.PATCH`); `appVersion` = upstream version; `kubeVersion` always set; `annotations.artifacthub.io/changes` updated each release; `prerelease: "true"/"false"`.

**Internal dependency pins** (ADR-0006): every `dependencies[]` item served by this repository bucket (`project`, `operator`, `sxapi`, `cluster-rbac`, `chaos-*`...) is pinned on the **highest version already published** (index of its `repository`) of the same `MAJOR.MINOR`, **strictly lower than the version of the chart that carries the pin** — never equal to it, or the chart cannot be rebuilt before its dependency is published. The release resolves them (`.tools/bump-pins.py --below <next version>`, called by `routerChartRelease`); never write one by hand. Upstream dependencies (kargo, vault, qdrant, gitlab, chaos-mesh, litmus, kube-monkey) keep their upstream version. A new chart, or the first release of a minor, is refused until its dependencies are published (release them first, alone).

**values.yaml rules**: First line `# Default values for <chart>.`; `context:` always first key; every top-level key has a comment; no French words.

**README.md sections (in order)**: title+badge → description → Requirements → Deploy on openshift (Connect/Install repo/Get info/Install) → Default values → Values files → Values dictionary → Deploy with ArgoCD → History.  
`## Values files` is mandatory: it describes the example files of the chart (`values-*.yaml` and `examples/`) and replaces `## Other available values`. The ArgoCD section is always titled `## Deploy with ArgoCD`.  
All history table rows must end with trailing `|`. `## History` is the last section; its table is pruned at each release (see README History pruning).
The full chart conventions (files, Chart.yaml, values, schema, README, ArgoCD deliverables, exceptions) are in [`docs/contribute-conventions.md`](docs/contribute-conventions.md); `.github/scripts/ci-check.sh conventions` reports the README ones (section order, titles, duplicates, `values-*.yaml` coverage by `Values files`), report only.

## Recurring misspellings — fix on sight

`theses resources` → `these resources` · `environement` → `environment` · `plateform` → `platform` · `ressource` → `resource` · `functionnal` → `functional` · `organisational` → `organizational` · `recommandations` → `recommendations` · `Others values availables` / `Other available values` → `Values files` · `graphana` → `grafana` · `projet` → `project`

## Tooling

```
sx-helm              ← main entrypoint, bash, routes to .tools/
.tools/config        ← shared config (sourced by cli AND included by Makefile)
.tools/cli           ← chart operations
.tools/cli-s3        ← AWS S3 sync helpers
.tools/history-prune.py ← README History table maintenance (called by cli)
```

Never edit hardcoded values inside `.tools/cli` or `sx-helm`; all tunables are in `.tools/config`.

### Key .tools/config variables

`STABLE_MAINRELEASE` / `STABLE_SUBRELEASE` · `WORK_BRANCH` / `MASTER_BRANCH` / `STABLE_BRANCH` · `HELM_REPO_AWSBUCKET` / `HELM_REPO_AWSDC` / `HELM_REPO_AWSPROFILE` · `HELM_REPO_BASEURL` · `RELEASE_TAG_SIGN` / `RELEASE_TAG_SIGNKEY` / `SXHELM_SIGN_KEY` · `DOC_ADD_HISTORY` · `HELM_REPO_ARCHIVE_RELEASES` / `HELM_REPO_LEGACY_RELEASES` · `HISTORY_PRUNE` / `HISTORY_KEEP_RECENT` / `HISTORY_GENERIC_REGEX`

### README History pruning

Each release inserts its row in the active History table of the chart README, then prunes the table (`.tools/history-prune.py`, tunables in `.tools/config`). Kept rows:
- the last row of every older branch (X.Y other than the chart's current branch)
- on the current branch: the first row, the `HISTORY_KEEP_RECENT` latest rows, every version referenced in the `dependencies` of any chart, and all non generic rows (de-duplicated by description, last occurrence wins)
- dropped: generic descriptions (`HISTORY_GENERIC_REGEX`), duplicated versions, rows without a valid `X.Y.Z` release

The active table is the last table of the `## History` section (`cluster-acm` and `sxapi` have several tables). Pruning only touches README files, never S3 packages, so dropped versions stay installable.

```bash
./sx-helm history-prune-all --dry-run   # report only
./sx-helm history-prune-all             # prune every chart README
./sx-helm <chart> history-prune         # one chart
```

### S3 sub-repos

| Path          | Purpose                        | Populated by                                               |
| ------------- | ------------------------------ | ---------------------------------------------------------- |
| `devel`       | Pre-release from devel branch  | `make publish-devel` / `/release-chart` / `/release-devel` |
| `stable`      | Production stable              | `make publish`                                             |
| `noschema`    | **Legacy**, frozen at 18.11.71 | not republished (`HELM_REPO_REPUBLISH_NOSCHEMA=true` forces it) |
| `release-<N>` | Charts for OCP minor release N | `make publish` / `make archive`                            |

**`noschema` is legacy.** Its packages (`<chart>-<version>-noschema.tgz`, 1194 files) were built once, up to 18.11.71 (OCP 4.18), by a process that no longer exists in this repository: nothing generates new `-noschema` packages, and `make release` / `make release-all` never touch it. `make publish` no longer touches it (set `HELM_REPO_REPUBLISH_NOSCHEMA=true` to re-index the frozen files in `docs/repos/noschema/index.yaml`); its index never contains a 21.x chart. Do not expect a new chart or version there, do not add it to new documentation, and send users of recent releases to `stable` or `release-<N>`. Keep the S3 path and the index published so that existing `helm repo add` commands keep working. Reviving it would require a new build step that strips `values.schema.json` from each package.

### Makefile usage

```bash
make release   CHART=cluster-nmstate [VERSION=21.3.199] [DESC="fix"]
make release-charts                  [VERSION=21.3.199] [DESC="..."]  # bump + package + upload, no merge/tag/push (normal path, RELEASE_ALL=true for every chart)
make release-all                     [VERSION=21.3.199] [DESC="stable update"]  # one-shot: also merges, tags and pushes
make publish        # regenerates stable/release-N S3 repos (noschema is frozen)
make publish-chart  CHART=cluster-nmstate
make lint/test/schema/package  CHART=cluster-nmstate
make lint-all / test-all / package-all
make archive / archive-legacy
make sync-pull  # S3 → local .reposync (same as ./sx-helm syncfroms3)
make sync-push  # local .reposync → S3: creates the missing keys only, never replaces or deletes
make delete     CHART=cluster-nmstate [FORCE_DELETE=yes]  # needs RELEASE_CONFIRM_S3_DELETE=yes, see Release guards
```

`INTERACTIVE=false` by default in Makefile. Run `make sync-pull` (`./sx-helm syncfroms3`) before every `make publish`: the new index is compared with the one that is served, and a local mirror that lacks a served version stops the publish (see Release guards).

### Release flow (single chart)

0. Edit, review and **commit** the chart changes on `devel`: a release commits only the files it writes and stops on any other change (see Release guards).
1. `make release CHART=<name>` — bumps Chart.yaml, replaces `targetRevision` in README, appends history row, syncs to `docs/charts/`, signs (the pinned key), packages, uploads `.tgz`+`.prov` to `.reposync/stable/` **and** `.reposync/$STABLE_MAINRELEASE/`, uploads to S3 (a published package is never replaced).
2. `make publish` — regenerates Helm index for stable/current repos (noschema is frozen), syncs to S3.
3. Push (`devel` → `master` → `stable` → signed tag).

**Pins**: `make release` rewrites the internal pins of the chart on the published versions below its new version (ADR-0006) and stops, writing nothing, when the index is unreachable or a dependency has no published version. A fix in `project`/`operator` does **not** reach its dependents by itself: (1) release and publish the dependency, (2) release the dependents that must take it **at a version above the dependency's** (project fixed and published as 21.3.413: `VERSION=21.3.414 make release CHART=<name>`; at 21.3.413 the pin would resolve to the version below, and the release prints a `WARNING` saying so). `sx-helm changed-charts` lists the dependents to release again and the version to exceed (`.tools/bump-pins.py --lagging`). `ci-check.sh static` proves offline that every pin is lower than its chart version; `.tools/bump-pins.py --check` and `release-preflight.sh` prove online that it is published; `release-verify.sh` checks the packages after a release.

### Release flow (all charts, step by step)

The release owner runs the chain by hand, nothing is merged, tagged or pushed before the checks pass:

1. `RELEASE_ALL=true INTERACTIVE=false VERSION=<next> DESC="..." make release-charts` — bumps, resolves the internal pins on the published versions below `<next>` (ADR-0006), packages and uploads every chart; no merge, no tag, no push. Without `RELEASE_ALL=true` only the charts changed since the last tag are released.
2. `.tools/release-preflight.sh` — read-only checks (pins published, schema, ArgoCD examples, contract and pin tests).
3. `make publish` — regenerates the indexes (stable, release-N).
4. `.tools/release-postflight.sh` and `.tools/release-verify.sh <next> [chart ...]` — read-only checks of what is served.
5. Promotion to `stable` and signed annotated tag (`git tag -u <RELEASE_TAG_SIGNKEY>`, the pinned key, verified with `git tag -v`), by hand.

`make release-all` does steps 1 to 5 in one go (bump + merge devel→master→stable + tag + push): it is not the normal path, use it only when the release owner asks for it.

**Dual S3 copy**: every package lands in both `stable/` and `release-N/` immediately after `make release`.

**Repository version**: a single-chart release (`make release CHART=`) does **not** update `.tools/repo-release`. After a batch of partial releases, set it by hand to the highest released version and commit it (the tag of `/release-stable` uses it, and an existing tag cannot be reused).
`make publish` itself merges `devel` into `master` and pushes both. Before releasing after a long network outage, make sure the Helm repository cache is fresh (`helm repo update`), otherwise dependency resolution fails and nothing is packaged.

### Release guards (security phase 0)

The release tooling refuses what it cannot prove; none of these is bypassed by a session. Owner-only variables are set by the release owner for one run, never by a session on its own.

- **Commit before releasing, on `devel` only.** A release runs on `$WORK_BRANCH` (`devel`) and stops anywhere else. It commits explicit paths only (the files it writes: `Chart.yaml`, `README.md`, the `docs/charts/` copy; for the repository release `.tools/repo-release`, `README.md`, `docs/index.md`) and stops, before bumping anything, on any other change in the chart directory (untracked and ignored files included) or, for a repository release, in the tree. Nothing is staged when a release starts. `RELEASE_ALLOW_PATHS="path ..."` (owner only) names **files** that exist, or tracked files deleted on purpose, that one release may carry; directories are refused, and the paths are printed and named in the commit message.
- **One key signs the tags and the packages.** `RELEASE_TAG_SIGNKEY` in `.tools/config` pins the full fingerprint (public key: `docs/pgp_keys.asc`). The tag is created with `git tag -u`, verified, and its signer compared with the pin; after each package the signer of its `.prov` is verified with gpg against `docs/pgp_keys.asc`, and a package signed by another key is deleted and the release stops. `SXHELM_SIGN_KEY` stays a user id (helm cannot select a key by fingerprint) and must match the pinned key alone in the signing keyring. `RELEASE_UNSIGNED_TAG=yes` (owner only) makes one unsigned tag, marked UNSIGNED and warned about at every step. Never push a tag that does not verify.
- **A published object is never replaced.** Packages and `.prov` files are created with a conditional write (`put-object --if-none-match '*'`); an existing object with the same SHA-256 is skipped, any other bytes, or a doubt (no checksum and no download), refuse the upload. `make sync-push` creates the missing keys only. `make publish` syncs packages first, the index last, never with `--delete`.
- **An index never loses a version.** Before a publish, the new `index.yaml` is compared with the served one (`.tools/index-guard.py`: versions, digests, urls). A stale or incomplete local mirror stops the publish: run `./sx-helm syncfroms3` first. `INDEX_ALLOW_REMOVE` lists the versions that may disappear: it is set by the tool after a confirmed delete, a session never sets it (`make publish` also reads it from the environment, and it then passes the guard).
- **A delete names its keys.** `make delete CHART=<name>` lists the objects of that chart and needs `RELEASE_CONFIRM_S3_DELETE=yes` (owner only) plus the chart name typed when interactive. `.claude/settings.json` denies, among others, `make delete`, `make sync-push`, `./sx-helm synctos3` and `aws s3 rm` to sessions.
- **One AWS entry point.** Every call goes through `awsCmd`, which adds `--profile $HELM_REPO_AWSPROFILE` when set (the owner opens the session, MFA included; the tooling never assumes a role).

The owner-only variables (`RELEASE_ALLOW_PATHS`, `RELEASE_UNSIGNED_TAG`, `RELEASE_CONFIRM_S3_DELETE`, `INDEX_ALLOW_REMOVE`, `FORCE_DELETE`) are protected by this rule only: the deny list of `.claude/settings.json` does not cover them (residual risk of ADR-0012).

Tests of these guards: `tests/release/` (`explicit-paths.sh`, `signed-tags.sh`, `immutable-publication.sh`, `package-signer.sh`), run with fake `aws`, `curl`, `git` pushes and temporary `HOME` and `GNUPGHOME`; nothing reaches S3 or the git remotes.

### Environment variables (cli)

| Variable       | Default | Purpose                                            |
| -------------- | ------- | -------------------------------------------------- |
| `INTERACTIVE`  | `true`  | `false` = skip `read -r` prompts (mandatory in CI) |
| `VERSION`      | `""`    | Force specific version instead of auto-increment   |
| `DESC`         | `""`    | Force release description                          |
| `FORCE_DELETE` | `""`    | release owner only: `yes` = skip delete confirmation |
| `RELEASE_ALLOW_PATHS` | `""` | release owner only: files (not directories) that one release may commit besides its own |
| `RELEASE_UNSIGNED_TAG` | `""` | release owner only: `yes` = one unsigned tag, marked UNSIGNED |
| `RELEASE_CONFIRM_S3_DELETE` | `""` | release owner only: `yes` = allow `make delete` to remove the objects of one chart |
| `INDEX_ALLOW_REMOVE` | `""` | release owner only: versions the new index may lose; set by the tool after a confirmed delete, never by a session |

---

## Slash commands (skills)

Defined in `.claude/commands/`. Staged release pipeline:

```
devel → /release-chart <name>  (single chart: bump + S3 + publish-devel)
      → /release-devel         (all charts: bump + S3 + publish-devel)
           → /release-master   (merge devel→master + publish + propagate master-4.x)
                → /release-stable (merge master→stable + publish + propagate stable-4.x + tag)
```

| Skill                | Args                  | What it does                                                                                      |
| -------------------- | --------------------- | ------------------------------------------------------------------------------------------------- |
| `/release-chart`     | `<name> [ver] [desc]` | Single chart: bump, package, upload S3, publish devel, push devel                                 |
| `/release-devel`     | `[ver] [desc]`        | All charts on devel: bump, package, publish devel, push devel                                     |
| `/release-master`    | —                     | Merge devel→master, publish stable repos, propagate master-4.x, push                              |
| `/release-stable`    | —                     | Merge master→stable, publish, propagate stable-4.x, tag, push                                     |
| `/new-major-release` | `<N>`                 | Init OCP major release N: update config, create docs/repos/N/, merge to master                    |
| `/new-chart`         | `<family>-<name>`     | New chart: gather inputs, copy, update Chart.yaml+README, clean templates, adjust values, publish |

- `release-charts` (make target) = bump the charts **changed since the latest release tag** (ADR-0001) **without** merging/tagging — safe to run multiple times on devel; `RELEASE_ALL=true` bumps every chart, `make changed-charts` lists the selection
- `release-all` (make target) = one-shot full flow: bumps (same selection rule, same pin resolution) + merges devel→master→stable + tags + pushes — not the normal path, see "Release flow (all charts, step by step)"

---

## ArgoCD deployment pattern (cluster-* charts)

Every `cluster-*` README must have a `## Deploy with ArgoCD` section with **one AppProject + three Applications**.

### Operator namespace naming rules (standardized 2026-06)

| Operator catalog / install mode           | Operator namespace                                   | Instance namespace |
| ----------------------------------------- | ---------------------------------------------------- | ------------------ |
| `redhat-operators` (any mode)             | chart-specific (e.g. `openshift-storage`)            | chart-specific     |
| Community/certified — **AllNamespaces**   | `openshift-operators` (no dedicated NS, no OG)       | `default-xxx`      |
| Community/certified — **OwnNamespace**    | `default-xxx` (OG enabled, no `target:`)             | `default-xxx`      |
| Community/certified — **SingleNamespace** | `openshift-xxx-operator` (OG watching `default-xxx`) | `default-xxx`      |

Applied namespaces per chart:
- `cluster-redis` → `default-redis` (OwnNamespace), EE variant → `default-redis-ee`
- `cluster-crunchy` → `default-crunchy` (OwnNamespace)
- `cluster-couchbase` → `default-couchbase` (OwnNamespace, `target:` removed)
- `cluster-mongo` → `default-mongo` (OwnNamespace)
- `cluster-nexus` → `default-nexus` (OwnNamespace)
- `cluster-kubecost` → `default-kubecost` (OwnNamespace)
- `cluster-vault-config` → `default-vault-config` (OwnNamespace, OG enabled)
- `cluster-config/sosreport` → `default-sosreport` (OwnNamespace, `target:` removed)
- `cluster-dvo` → `openshift-operators` (AllNamespaces, OG disabled, project.enabled=false)
- `cluster-mustgather` → `openshift-operators` (AllNamespaces, OG disabled, project.enabled=false)
- `cluster-gpu` → `nvidia-gpu-operator` (AllNamespaces dedicated, OG `all-ns`)

### Application split

| Application            | Wave   | Enabled flags                                 | Destination                 |
| ---------------------- | ------ | --------------------------------------------- | --------------------------- |
| `cluster-xxx-project`  | `"1"`  | `project.enabled: true`, all others `false`   | operator/instance namespace |
| `cluster-xxx-operator` | `"5"`  | `operator.enabled: true`, all others `false`  | operator namespace          |
| `cluster-xxx-app`      | `"10"` | `<feature>.enabled: true`, all others `false` | instance namespace          |

**Critical**: explicitly set all non-relevant flags to `false` in every Application's `helm.values`. Omitting causes `SharedResourceWarning`.

For AllNamespaces operators in `openshift-operators`: set `project.enabled: false` (no project wave needed), `operator.operatorGroup.enabled: false` (global OG already exists).

### Finalizers

- `-operator` and `-app` Applications: add `resources-finalizer.argocd.argoproj.io`
- `-project` Application: **no finalizer** (deadlock risk when namespace is slow to terminate)

**Deletion order**: `-app` first → CR cleanup → `-operator` → `-project`. Never delete operator before CRs (finalizer handler disappears → namespace stuck Terminating).

### ignoreDifferences — common patterns

```yaml
# CR finalizers (all operators add these post-creation)
ignoreDifferences:
  - group: <operator-api-group>
    kind: <CR-kind>
    jsonPointers:
      - /metadata/finalizers
```

ODF StorageCluster (extended — operator mutates many fields):
```yaml
ignoreDifferences:
  - group: ocs.openshift.io
    kind: StorageCluster
    jqPathExpressions:
      - .metadata.finalizers
      - .metadata.annotations["uninstall.ocs.openshift.io/cleanup-policy"]
      - .metadata.annotations["uninstall.ocs.openshift.io/mode"]
      - .spec.version
      - .spec.encryption.keyRotation
      - .spec.managedResources
      - .spec.storageDeviceSets[].replica
```

ODF OperatorGroup (OLM mutates after install, on `-operator` Application):
```yaml
ignoreDifferences:
  - group: operators.coreos.com
    kind: OperatorGroup
    name: openshift-storage
    namespace: openshift-storage
    jsonPointers:
      - /metadata/annotations/olm.providedAPIs
      - /spec/upgradeStrategy
  - group: console.openshift.io
    kind: ConsolePlugin
    name: odf-console
    jqPathExpressions:
      - .spec
      - .metadata.annotations
      - .metadata.labels
```

| Chart              | group                                 | kind                      |
| ------------------ | ------------------------------------- | ------------------------- |
| cluster-odf        | `ocs.openshift.io`                    | `StorageCluster`          |
| cluster-mtv        | `forklift.konveyor.io`                | `ForkliftController`      |
| cluster-acm        | `operator.open-cluster-management.io` | `MultiClusterHub`         |
| cluster-kafka      | `kafka.strimzi.io`                    | `Kafka`                   |
| cluster-istio      | `maistra.io`                          | `ServiceMeshControlPlane` |
| cluster-logging    | `logging.openshift.io`                | `ClusterLogging`          |
| cluster-sso        | `keycloak.org`                        | `Keycloak`                |
| cluster-rhbk       | `k8s.keycloak.org`                    | `Keycloak`                |
| cluster-quay       | `quay.redhat.com`                     | `QuayRegistry`            |
| cluster-crunchy    | `postgres-operator.crunchydata.com`   | `PostgresCluster`         |
| cluster-mongo      | `mongodb.com`                         | `MongoDB`                 |
| cluster-mustgather | `redhatcop.redhat.io`                 | `MustGather`              |
| cluster-3scale     | `apps.3scale.net`                     | `APIManager`              |
| cluster-grafana    | `grafana.integreatly.org`             | `Grafana`                 |

### CR template sync-waves

| Resource type                    | Wave      |
| -------------------------------- | --------- |
| Namespace / Project              | `-10`     |
| OperatorGroup                    | `-6`      |
| Subscription / CSV               | `-5`      |
| Secrets, RBAC, ServiceAccount    | `1`       |
| Jobs (e.g. node labeler)         | `5`       |
| ConsolePlugin                    | `10`      |
| Main CR (StorageCluster, Kafka…) | `15`      |
| Secondary CRs (topics, realms…)  | `30`–`50` |

Do **not** declare `finalizers` in CR templates — operators manage them.

### Known issues / OLM drift

- OperatorGroup gets extra OLM annotations after creation → ArgoCD OutOfSync on OperatorGroup — **expected, do not fix**.
- `additionalLabels` as YAML map causes `wrong type for value; expected string` in namespace templates → override with `additionalLabels: ""` in Application inline values.
- `vault-config-operator` only supports AllNamespaces → use `openshift-operators` with `operator.operatorGroup.enabled: false`; dedicated OG causes `UnsupportedOperatorGroup` CSV failure.
- `cluster-vault` noinfra: `vault.global.enabled: false` disables ALL vault components → must override `vault.global.enabled: true` in vault-app inline values.
- AppProjects can be pruned by app-of-apps. If `InvalidSpecError: project does not exist`, re-apply AppProject and force-refresh the Application.
- OCP injects `imagePullSecrets`/`secrets` into ServiceAccount `default` → add `ignoreDifferences` on jsonPointers `/imagePullSecrets` and `/secrets` for the project wave Application.
- **Secrets leaking across waves**: when `values-startx_noinfra.yaml` sets `externalComponents.*.enabled: true`, the operator wave must explicitly override each sub-key to `false` (not just the parent `enabled: false`).

### ODF prerequisite — node labeling

```bash
oc label node <node-name> cluster.ocs.openshift.io/openshift-storage='' --overwrite
```

### Emergency cleanup — stuck Terminating namespaces

```bash
# Remove finalizer from stuck CR
oc patch <cr-kind> <cr-name> -n <namespace> \
  --type=json -p '[{"op":"remove","path":"/metadata/finalizers"}]'

# Remove resources-finalizer from stuck Applications
oc get applications.argoproj.io -n openshift-gitops -o json | \
  python3 -c "
import json,sys
d=json.load(sys.stdin)
for item in d['items']:
    if item['metadata'].get('deletionTimestamp') and item['metadata'].get('finalizers'):
        print(item['metadata']['name'])
" | xargs -I{} oc patch application.argoproj.io {} -n openshift-gitops \
  --type=json -p '[{"op":"remove","path":"/metadata/finalizers"}]'
```

### Charts with ArgoCD examples (done)

`cluster-nexus` · `cluster-nfd` · `cluster-nmstate` · `cluster-3scale` · `cluster-kubecost` · `cluster-mustgather` · `cluster-acm` · `cluster-acs` · `cluster-ansible` · `cluster-argocd` · `cluster-auth` · `cluster-certmanager` · `cluster-cloudnativedb` · `cluster-compliance` · `cluster-config` · `cluster-console` · `cluster-costs` · `cluster-couchbase` · `cluster-crunchy` · `cluster-descheduler` · `cluster-devworkspaces` · `cluster-dvo` · `cluster-etcdbackup` · `cluster-gitlab` · `cluster-gpu` · `cluster-istio` · `cluster-kafka` · `cluster-kargo` · `cluster-kasten` · `cluster-kepler` · `cluster-knative` · `cluster-kubevirt` · `cluster-localstorage` · `cluster-logging` · `cluster-machine` · `cluster-maintenance` · `cluster-mongo` · `cluster-mtc` · `cluster-mtr` · `cluster-mtv` · `cluster-oadp` · `cluster-odf` · `cluster-ods` · `cluster-pipeline` · `cluster-ptp` · `cluster-quay` · `cluster-rbac` · `cluster-redis` · `cluster-router` · `cluster-sso` · `cluster-storage` · `cluster-storage-efs` · `cluster-trident` · `cluster-vault` · `cluster-vault-config` · `cluster-vpa` · `cluster-coo` · `cluster-cudn` · `cluster-dell-csm` · `cluster-eck` · `cluster-grafana` · `cluster-keepalived` · `cluster-loki` · `cluster-metallb` · `cluster-network-observability` · `cluster-percona` · `cluster-qdrant` · `cluster-rhbk` · `cluster-opensearch` · `cluster-lasuite`

### Atomic update process per chart

1. Update `appVersion` in `Chart.yaml`
2. Update version, channel, namespace names in `values.yaml` and all `values-startx*.yaml`
3. Add `## Deploy with ArgoCD` section to `README.md`; `cp README.md docs/charts/<name>.md`
4. Review and commit steps 1–3 on `devel`, then `make release CHART=<name>` and `make publish` — publishes to S3 (a release stops on uncommitted changes)
5. Deploy the 3 ArgoCD Applications on test cluster using the newly published `targetRevision`
6. Verify sync; fix values/templates if needed; re-release if needed
7. Update CLAUDE.md charts-done list

**Never test on cluster with old S3-indexed version — release first.**

---

## cluster-argocd values-app pattern (2026-06)

The `cluster-argocd` chart provides a unified deployment model for all other charts via ArgoCD. Each chart with ArgoCD examples now has a corresponding **`values-app-<chart>.yaml`** file.

### Structure of values-app-*.yaml files

```yaml
argocd_project:
  enabled: false
  list:
    - name: 'infra-<short-name>'  # prefix varies: infra- for cluster-*, chaos- for chaos-*, app- for example-*
      namespace: 'openshift-gitops'
      sourceRepos: [...]
      destinations: [...]
      clusterResourceWhitelist: [...]  # optional

application:
  enabled: false
  list:
    - name: 'infra-<short-name>-project'  # Project wave (no finalizer)
      project: '<original-chart-name>'     # e.g., 'cluster-quay'
      source:
        repo: 'https://gitlab.com/startx1/helm.git'
        chart: '<chart-name>'
        rev: '21.3.x'
      helm: |
        valueFiles:
          - values-app-<chart>.yaml
        parameters:
          - name: context.cluster
            value: "example"
          - name: context.environment
            value: "dev"
          - name: argocd_repocreds.enabled
            value: "true"
          - name: argocd_project.enabled
            value: "true"
          - name: application.enabled
            value: "true"
        values: |
          project:
            enabled: true
    - name: 'infra-<short-name>-operator'  # Operator wave (with finalizer)
      # ... similar structure with operator.enabled: true
    - name: 'infra-<short-name>-app'       # Application wave (with finalizer)
      # ... similar structure with feature flags
```

### Naming conventions

- **AppProject name**: Strip `cluster-`/`example-` prefix, apply type prefix:
  - `cluster-*` → `infra-<name>` (e.g., `cluster-quay` → `infra-quay`)
  - `chaos-*` → `chaos-<name>` (e.g., `chaos-cerberus` → `chaos-cerberus`)
  - `example-*` → `app-<name>` (e.g., `example-sxapi` → `app-sxapi`)
- **Application names**: Same prefixing logic + `-project`/`-operator`/`-app` suffix
- **ValueFiles**: Point to `values-app-<chart>.yaml` for each Application (enables nested deployments)

### Process for new charts

1. Chart gets `## Deploy with ArgoCD` examples section in README.md
2. Examples extracted to `charts/<name>/examples/argocd/` via `process_argocd.py`
3. **Auto-generate** `values-app-<chart>.yaml` in `charts/cluster-argocd/`:
   ```bash
   python3 /tmp/generate_values_app_v3.py
   # or add manually following the pattern above
   ```
4. **Optional variants** (e.g., security, custom values): `values-app-<chart>-<variant>.yaml`
   - Example: `values-app-cluster-quay-sec.yaml` (uses `values-startx_noinfra-secvuln.yaml` instead of `values-startx_noinfra-quay.yaml`)
5. Add an entry to `values-aoa-infra-min.yaml` / `values-aoa-infra-all.yaml` (or other `values-aoa-infra-*.yaml` files) to test/deploy the chart

### Current coverage (84 values-app files)

One `values-app-<chart>.yaml` per chart with ArgoCD examples (updated 2026-12, cluster-opensearch and cluster-lasuite added): cluster-* charts, chaos and chaos-* (7), and operator, project, sxapi, unifai.
Variants such as `values-app-cluster-quay-sec.yaml` come on top. In `application.list[].source` the template reads `repo` / `rev`
(aliases `repoURL` / `targetRevision`, default repository `https://gitlab.com/startx1/helm.git` on `master`): set the revision explicitly (`stable`).

Example-* charts (11 total) have no ArgoCD examples — not included.

---

## Chaos chart specifics

| Chart            | Tool        | Role                                                                       |
| ---------------- | ----------- | -------------------------------------------------------------------------- |
| `chaos-cerberus` | Cerberus    | Watchdog — global cluster health check via API (go/no-go signal)           |
| `chaos-kraken`   | krkn        | Chaos engine — one-shot Job, engine `core` (krkn image) or `hub` (krkn-hub) |
| `chaos-pipeline` | Tekton      | Chaos pipelines `chaos-infra` / `chaos-application` (krkn tasks, cerberus gate) |
| `chaos-litmus`   | Litmus      | Chaos engineering platform — portal + workflows + scheduler                |
| `chaos-mesh`     | Chaos Mesh  | GUI-driven chaos engine — PodChaos, NetworkChaos, TimeChaos CRs            |
| `chaos-monkey`   | Kube-monkey | Random pod terminator — opt-in via Deployment labels during business hours |

Every chaos chart README must have `## Usage examples` (after the values dictionary, before `## Deploy with ArgoCD`; `## History` stays last) with minimum 3 examples: (1) default/full stack, (2) minimal, (3) advanced, and an **Upstream project** line (repository, version, image) under the description.

Rules for the krkn based charts (`chaos-cerberus`, `chaos-kraken`, `chaos-pipeline`):
- Generic only: no cluster name, cloud identifier, customer or application name in templates, values or examples. Application targets are values or pipeline parameters.
- Nothing runs by default: every scenario is `enabled: false` in `chaos-kraken`; `chaos-pipeline` never renders a `PipelineRun` (start runs with `examples/tekton/*.yaml`, `generateName`).
- No scenario shipped by default targets etcd or control plane nodes.
- Images: krkn pinned by tag and digest; cerberus pinned by digest (no versioned tag upstream); krkn-hub by tag (rolling tags rebuilt weekly, a pinned digest can disappear).
- The krkn configuration reference is `config/config.yaml` of the krkn-chaos/krkn repository (also in the image), not the website.
- The krkn and cerberus containers run unprivileged on a writable copy in `/tmp` (the images expect a fixed user); no custom SCC. Exception: node level scenarios (hog, network chaos, time) start privileged helper pods, so the chart binds its service account to the standard `privileged` SCC in `privilegedNamespaces` when such a scenario is enabled (`privilegedWorkloads: auto`). Access is the chart service account with a dedicated ClusterRole (`rbac.extraRules`, `rbac.clusterAdmin`).

---

## Commit convention

No mandatory signature for helm-repository (unlike go-libs). Use:

```
[chart/<name>] <verb>: <description>
[docs] <description>
```

## Copyright

GPL-3.0-or-later. Maintainer: dev@startx.fr

## Known issues reference

See [`.claude/KNOWN_ISSUES.md`](.claude/KNOWN_ISSUES.md) for recurring bugs to fix when touching a chart.
