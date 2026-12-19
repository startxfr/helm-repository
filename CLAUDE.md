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

**Chart.yaml rules**: `type: application`; `version` = `MAJOR.MINOR.PATCH` with the MAJOR aligned to OCP (21 = OCP 4.21, see ADR-0014); `appVersion` = upstream version; `kubeVersion` always set, as a minimum only; `annotations.artifacthub.io/changes` updated each release; `prerelease: "true"/"false"`.

**Version scheme and release lines** (ADR-0014): the MAJOR is the OpenShift release (21 for OCP 4.21, 22 for OCP 4.22; from OpenShift 5, 100 x the OpenShift major + minor: 500, 501, 600, so `21 < 22 < 500`: a tool never assumes a MAJOR of two digits). The MINOR is the compatibility wave of a line and starts at the OpenShift z-stream at the opening of the line; the PATCH is the atomic change. Line 21 goes into security-only maintenance when line 22 opens, on branches `devel-21`, `master-21`, `stable-21` (each with its own `.tools/config`, protected on GitHub and GitLab before the first push, the same tooling on every line, one index per line). `kubeVersion` is a minimum only, no maximum: the separation between lines is the `release-<N>` repository a consumer pins. A line reaches `stable` at its general availability only.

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
Makefile             ← the single public entry point: one target per verb, no logic, runs .tools/run
.tools/run           ← the router: fixed verbs, parameters in the environment and checked, clean environment
sx-helm              ← legacy router, kept until the permission rules that name it are replaced, then removed
.tools/config        ← shared config (sourced by cli)
.tools/cli           ← chart operations
.tools/cli-s3        ← AWS S3 sync helpers
.tools/history-prune.py ← README History table maintenance (called by cli)
```

Never edit hardcoded values inside `.tools/cli` or `.tools/run`; all tunables are in `.tools/config`.

**One entry point (make).** Every make target runs `.tools/run` with one fixed verb (`/bin/bash -p '<repository>/.tools/run' <verb>`). `CHART`, `VERSION`, `DESC`, `REF`, `CHARTS`, `DRY_RUN` reach it through the environment, never inside a recipe line: a value with a quote, a semicolon or `$( )` never becomes shell text. The Makefile is the anchor, so it fixes what a caller could change: the list of parameters, the shell, the default goal, the extra prerequisites and the path of `.tools/run` are `override`, an implicit rule cannot rebuild it, a variable of the command line that is not a parameter (`RUN=`, `SHELL=`, `.SHELLFLAGS=`, `PARAMETERS=`, `MAKEFILE_LIST=`, `need=`...) stops make, and so do `make -e`, a `MAKEFILES` variable and an `--eval` option; the parameters are stored raw (`override X := $(value X)`), so make never expands `DESC='$(shell id)'`. Limit: make reads the `--eval` text, the files of `MAKEFILES` and the operators `!=` and `:=` of a command-line variable before the Makefile, so a `$(shell ...)` in them has already run: for those forms the control is the permission rules. `.tools/run` accepts one verb of a fixed list, matched exactly, and runs only in privileged mode (`bash -p`: it refuses `bash .tools/run`); it re-executes itself under `env -i` with a whitelist (so that not even an exported function `BASH_FUNC_x%%` survives), takes `HOME` from the passwd database, sets `KUBECONFIG=/dev/null` and the python isolation variables, and asserts the result. It checks each parameter against an allow-list pattern before anything else runs (chart name, `X.Y.Z`, a description of printable ASCII without `< > &`, backtick, dollar, backslash, pipe, brace or bracket, a plain git reference, `yes` for the flags and `true` for `RELEASE_ALL`, the form of `RELEASE_ALLOW_PATHS` and `INDEX_ALLOW_REMOVE`, a `TMPDIR` outside the repository), refuses `INTERACTIVE=true`, and stops when `.tools/config` does not load to its last line (the sentinel `SX_CONFIG_COMPLETE`); a verb that signs also needs `SXHELM_SIGN=enabled` and a 40 character `RELEASE_TAG_SIGNKEY`. This is hygiene, not a boundary: the caller still chooses `PATH`, `TMPDIR` and the AWS credentials, and the owner-only variables are kept. The controls that hold are the credentials and keys that the sandbox hides from a session, the owner-only variables, the key and the passphrase file of the signature (hidden from a session by the sandbox), the release guards of `.tools/cli`, and the permission rules. The proxy variables are kept, the CA variables (`SSL_CERT_FILE`, `AWS_CA_BUNDLE`...) are not: a corporate proxy that needs its own CA is configured through a reviewed `.tools/config` change, never the caller's environment. The legacy `./sx-helm` has its own router and none of these checks until it is removed. **Permissions:** `.tools/run` is a second way to the actions of the make targets: the rules of `.claude/settings.json` ask on every direct call of the router and deny `.tools/run delete` and `.tools/run sync-push`, as they deny `make delete` and `make sync-push` (see the permission model below for the spellings that are only asked or not matched). `make delete` is for the release owner: the router refuses the verb unless `RELEASE_CONFIRM_S3_DELETE=yes` is set, before anything changes; `INTERACTIVE=true` is refused, so no chart name is typed; the deny rule keeps it from a session.

### Key .tools/config variables

`STABLE_MAINRELEASE` / `STABLE_SUBRELEASE` · `WORK_BRANCH` / `MASTER_BRANCH` / `STABLE_BRANCH` · `HELM_REPO_AWSBUCKET` / `HELM_REPO_AWSDC` / `HELM_REPO_AWSPROFILE` · `HELM_REPO_BASEURL` · `RELEASE_TAG_SIGN` / `RELEASE_TAG_SIGNKEY` / `SXHELM_SIGN_KEY` · `DOC_ADD_HISTORY` · `HELM_REPO_ARCHIVE_RELEASES` / `HELM_REPO_LEGACY_RELEASES` · `HISTORY_PRUNE` / `HISTORY_KEEP_RECENT` / `HISTORY_GENERIC_REGEX`

### README History pruning

Each release inserts its row in the active History table of the chart README, then prunes the table (`.tools/history-prune.py`, tunables in `.tools/config`). Kept rows:
- the last row of every older branch (X.Y other than the chart's current branch)
- on the current branch: the first row, the `HISTORY_KEEP_RECENT` latest rows, every version referenced in the `dependencies` of any chart, and all non generic rows (de-duplicated by description, last occurrence wins)
- dropped: generic descriptions (`HISTORY_GENERIC_REGEX`), duplicated versions, rows without a valid `X.Y.Z` release

The active table is the last table of the `## History` section (`cluster-acm` and `sxapi` have several tables). Pruning only touches README files, never S3 packages, so dropped versions stay installable.

```bash
make history-prune-all DRY_RUN=yes      # report only
make history-prune-all                  # prune every chart README
make history-prune CHART=<chart>        # one chart
```

### S3 sub-repos

| Path          | Purpose                        | Populated by                                               |
| ------------- | ------------------------------ | ---------------------------------------------------------- |
| `devel`       | Pre-release from devel branch  | `make publish-devel` (no release uploads there; its index dates from 2026-11-18) |
| `stable`      | Production stable              | `make publish`                                             |
| `noschema`    | **Legacy**, frozen at 18.11.71 | not republished (`HELM_REPO_REPUBLISH_NOSCHEMA=true` forces it) |
| `release-<N>` | Charts of the line N (the chart MAJOR, ADR-0014) | `make publish` / `make archive`                    |

**`noschema` is legacy.** Its packages (`<chart>-<version>-noschema.tgz`, 1194 files) were built once, up to 18.11.71 (OCP 4.18), by a process that no longer exists in this repository: nothing generates new `-noschema` packages, and `make release` / `make release-oneshot` never touch it. `make publish` no longer touches it (set `HELM_REPO_REPUBLISH_NOSCHEMA=true` to re-index the frozen files in `docs/repos/noschema/index.yaml`); its index never contains a 21.x chart. Do not expect a new chart or version there, do not add it to new documentation, and send users of recent releases to `stable` or `release-<N>`. Keep the S3 path and the index published so that existing `helm repo add` commands keep working. Reviving it would require a new build step that strips `values.schema.json` from each package.

### Makefile usage

```bash
make release   CHART=cluster-nmstate [VERSION=21.3.199] [DESC="fix"]
make release-charts                  [VERSION=21.3.199] [DESC="..."]  # bump + package + upload, no merge/tag/push (normal path, RELEASE_ALL=true for every chart)
make release-oneshot                 [VERSION=21.3.199] [DESC="stable update"]  # one-shot: also merges, tags and pushes (was release-all)
make publish        # regenerates stable/release-N S3 repos (noschema is frozen)
make publish-chart  CHART=cluster-nmstate
make lint/test/schema/package  CHART=cluster-nmstate
make lint-all / test-all / package-all
make archive / archive-legacy
make line-check LINE=21   # read-only: devel-21, master-21, stable-21 against devel, and their protection on GitHub and GitLab
make sync-pull  # S3 → local .reposync (same as ./sx-helm syncfroms3)
make sync-push  # local .reposync → S3: prints the plan; with the owner's RELEASE_CONFIRM_S3_PUSH=yes creates the package pairs the bucket lacks, after checks, never replaces or deletes
make delete     CHART=cluster-nmstate [FORCE_DELETE=yes]  # release owner: needs RELEASE_CONFIRM_S3_DELETE=yes, see Release guards
```

`INTERACTIVE=false` is the only value that the router accepts (a prompt would read an answer that no pattern checked). Run `make sync-pull` (`./sx-helm syncfroms3`) before every `make publish`: the new index is compared with the one that is served, and a local mirror that lacks a served version stops the publish (see Release guards).

### Release flow (single chart)

0. Edit, review and **commit** the chart changes on `devel`: a release commits only the files it writes and stops on any other change (see Release guards).
1. `make release CHART=<name>` — bumps Chart.yaml, replaces `targetRevision` in README, appends history row, syncs to `docs/charts/`, signs (the pinned key), packages, uploads `.tgz`+`.prov` to `.reposync/stable/` **and** `.reposync/$STABLE_MAINRELEASE/`, uploads to S3 (a published package is never replaced).
2. `make stable-keep`, review the diff of `.tools/stable-keep.txt` (the versions that leave and enter the stable index) and commit it; then `make publish` — regenerates Helm index for stable/current repos (noschema is frozen), syncs to S3.
3. Push (`devel` → `master` → `stable` → signed tag).

**Pins**: `make release` rewrites the internal pins of the chart on the published versions below its new version (ADR-0006) and stops, writing nothing, when the index is unreachable or a dependency has no published version. A fix in `project`/`operator` does **not** reach its dependents by itself: (1) release and publish the dependency, (2) release the dependents that must take it **at a version above the dependency's** (project fixed and published as 21.3.413: `VERSION=21.3.414 make release CHART=<name>`; at 21.3.413 the pin would resolve to the version below, and the release prints a `WARNING` saying so). `sx-helm changed-charts` lists the dependents to release again and the version to exceed (`.tools/bump-pins.py --lagging`). `ci-check.sh static` proves offline that every pin is lower than its chart version; `.tools/bump-pins.py --check` and `release-preflight.sh` prove online that it is published; `release-verify.sh` checks the packages after a release.

### Release flow (all charts, step by step)

The release owner runs the chain by hand, nothing is merged, tagged or pushed before the checks pass:

1. `RELEASE_ALL=true INTERACTIVE=false VERSION=<next> DESC="..." make release-charts` — bumps, resolves the internal pins on the published versions below `<next>` (ADR-0006), packages and uploads every chart; no merge, no tag, no push. Without `RELEASE_ALL=true` only the charts changed since the last tag are released.
2. `.tools/release-preflight.sh` — read-only checks (pins published, schema, ArgoCD examples, contract and pin tests).
3. `make stable-keep` (review and commit `.tools/stable-keep.txt`), then `make publish` — regenerates the indexes (stable, release-N).
4. `.tools/release-postflight.sh` and `.tools/release-verify.sh <next> [chart ...]` — read-only checks of what is served.
5. Promotion to `stable` and signed annotated tag (`git tag -u <RELEASE_TAG_SIGNKEY>`, the pinned key), by hand, then `make verify-tag VERSION=<next>` (read-only, local tag: the signature is checked by gpgv against `docs/pgp_keys.asc`, the signer must be the pin and the signed text must name this tag and the commit it points to).

`make release-oneshot` does steps 1 to 5 in one go (bump + merge devel→master→stable + tag + push): it is not the normal path, use it only when the release owner asks for it.

**Dual S3 copy**: every package lands in both `stable/` and `release-N/` immediately after `make release`.

**Repository version**: a single-chart release (`make release CHART=`) does **not** update `.tools/repo-release`. After a batch of partial releases, set it by hand to the highest released version, the version of the batch being promoted, and commit it. The tag of `/release-stable` is created from it and must equal the version the charts were released at, so that version must not be tagged yet; if it is, release the charts again at a new, untagged version first (a tag is never reused, see Release guards).
`make publish` itself merges `devel` into `master` and pushes both. Before releasing after a long network outage, make sure the Helm repository cache is fresh (`helm repo update`), otherwise dependency resolution fails and nothing is packaged.

### Release guards (security phase 0)

The release tooling refuses what it cannot prove; none of these is bypassed by a session. Owner-only variables are set by the release owner for one run, never by a session on its own.

- **Commit before releasing, on `devel` only.** A release runs on `$WORK_BRANCH` (`devel`) and stops anywhere else. It commits explicit paths only (the files it writes: `Chart.yaml`, `README.md`, the `docs/charts/` copy; for the repository release `.tools/repo-release`, `README.md`, `docs/index.md`) and stops, before bumping anything, on any other change in the chart directory (untracked and ignored files included) or, for a repository release, in the tree. Nothing is staged when a release starts. `RELEASE_ALLOW_PATHS="path ..."` (owner only) names **files** that exist, or tracked files deleted on purpose, that one release may carry; directories are refused, and the paths are printed and named in the commit message.
- **One key signs the tags and the packages.** `RELEASE_TAG_SIGNKEY` in `.tools/config` pins the full fingerprint (public key: `docs/pgp_keys.asc`). The tag is created with `git tag -u` and verified by gpgv against `docs/pgp_keys.asc`, as the packages are (not by `git tag -v`, which runs the `gpg.program` of the git config and the keyring of the user): its signer must be the pin, and the signed text must name the tag and the commit it points to (`make verify-tag VERSION=` checks a local tag, read-only: the pin and `docs/pgp_keys.asc` must be the committed ones, it says nothing about the remotes, and the commit it compares with is the one the tag itself names; the signed object must be exactly the signed text, one PGP signature block and nothing after it, made by the pinned key itself, class 00, SHA-256 or stronger); after each package the signer of its `.prov` is verified with gpg against `docs/pgp_keys.asc`, and a package signed by another key is deleted and the release stops. `SXHELM_SIGN_KEY` stays a user id (helm cannot select a key by fingerprint) and must match the pinned key alone in the signing keyring. `RELEASE_UNSIGNED_TAG=yes` (owner only) makes one unsigned tag, marked UNSIGNED and warned about at every step. Never push a tag that does not verify.
- **A published object is never replaced.** Packages and `.prov` files are created with a conditional write (`put-object --if-none-match '*'`); an existing object with the same SHA-256 is skipped, any other bytes, or a doubt (no checksum and no download), refuse the upload. `make sync-push` prints its plan and, with the owner's `RELEASE_CONFIRM_S3_PUSH=yes`, creates ONLY package keys the bucket lacks (an allowlist `<stable|devel|release-N|N>/<chart>-<X.Y.Z>.tgz` and `.tgz.prov`, never an `index.yaml` or another file), as pairs (package first, stable before the line), after checking that the `.prov` is signed by the pinned key and names the sha256 of the package, that the stable and the release-N copies are byte-identical and that the digest matches the index entry of the mirror; anything left out is listed and makes it exit non-zero. `make publish` syncs packages first, the index last, never with `--delete`, and with signing on (`SXHELM_SIGN="enabled"` in `.tools/config`, the production value: a change of that line switches the rule off, so review it) it uploads a new package only with its `.prov` (signed by the pinned key, naming its sha256), a `.prov` only with its package. The copy of a version in the other repository of its pair (stable and the line of its MAJOR: a 20.x version pairs with 20/, never with 21/) must have the same bytes, for sync-push and for the new packages of `make publish`: the copy on the bucket is compared by SHA-256 (unknown is a refusal), one that is not there must be local and identical, and a pair of which only one object is on the bucket (half published) is a dead version whose other copies are never created. `publish`, `publish-devel`, `archive`, `archive-legacy` and `sync-push` refuse to run unless `SXHELM_SIGN="enabled"` and a pinned key are in `.tools/config`, in the cli itself (`./sx-helm` does not go through `.tools/run`); `.tools/config` and `docs/pgp_keys.asc` are compared as git blobs with HEAD (a file hidden by assume-unchanged or skip-worktree is refused). The plan is checked once, then each key is put: a local file that changes in between is not checked again (the owner's machine). Through make the prompt never runs (`INTERACTIVE` is false), so `RELEASE_CONFIRM_S3_PUSH=yes` is the only gate; without it the command prints the plan and exits non-zero when keys remain to create, so `make sync-push && make publish` cannot go on. `make publish`, `publish-devel`, `archive`, `archive-legacy` and `sync-push` need `SXHELM_SIGN="enabled"` and a full `RELEASE_TAG_SIGNKEY` in `.tools/config` (the router refuses them otherwise), and a publish checks the packages of stable and release-N before it generates the first index. A provenance file is exactly one clearsigned message (no byte before the header or after the end), and the sha256 of the package is read only from the signed text gpgv writes. A release uploads in a fixed order (stable package, stable `.prov`, release-N package, release-N `.prov`) and stops at the first upload that fails: a refused package means its `.prov` is never sent, the chart counts as failed and the run ends non-zero. The tool then removes from `.reposync`, by their exact paths, the copies this run made that are not in the bucket (the upload failed or was not attempted), keeps the ones that were uploaded and the files that were there before the run, prints where each of the four keys is, and prints the command that releases the chart again at a new version (the version of the failed run is committed and may be half published, and a package already in the bucket is never replaced): do not run `make publish` before that release is done.
- **An index never loses a version.** Before a publish, the new `index.yaml` is compared with the served one (`.tools/index-guard.py`: versions, digests, urls). A stale or incomplete local mirror stops the publish: run `./sx-helm syncfroms3` first. `INDEX_ALLOW_REMOVE` lists the versions that may disappear: it is set by the tool after a confirmed delete, a session never sets it (`make publish` also reads it from the environment, and it then passes the guard). **Exception, the stable index (owner decision of 2026-12-17):** it serves only the versions of `.tools/stable-keep.txt`, a list that `make stable-keep` generates from the rule of `.tools/config` (`STABLE_KEEP_RECENT` latest versions of the current major of each chart, the exact-version dependencies of every kept version, the latest version of each chart of the older majors and of each major of `STABLE_KEEP_MAJORS`, every version no other index serves, and every exact version that an Application of the repository pins in `charts/cluster-argocd/values*.yaml` or `charts/*/examples/argocd`; a pinned version or a dependency that stable lost makes `make stable-keep` stop until the package is restored in the mirror). The owner reviews and commits the list; publish refuses a list that is missing, not committed or out of date, indexes the listed packages only (a `sync-pull` that brings the others back changes nothing), and the guard accepts the removal of exactly the served versions the list leaves out, never of the latest version of a chart without a higher one. The packages stay in the bucket and in their `release-<N>` index. **Accepted limits (owner decision of 2026-12-17):** the dependencies of the older-major versions that the list keeps are not followed, so stable does not serve those exact dependency versions: the packages vendor their dependencies, an install does not need them in the index, and they stay in their `release-<N>` index. A consumer outside this repository that pins an old stable version which is not in the list, and that no Application of this repository pins, no longer finds it in the stable index: the package stays at its stable URL, and the version is served by `release-<N>`, the repository to use.
- **A delete names its keys.** `make delete CHART=<name>` is refused by the router unless `RELEASE_CONFIRM_S3_DELETE=yes` (owner only) is set, before anything changes; it then removes the chart directory and its `docs/charts/` copy and commits. With `FORCE_DELETE=yes` it also lists the objects of that chart in the bucket (`stable/`, `release-<N>/`) and removes exactly those; the gate is read before the tree changes. The chart name is typed only through the legacy `./sx-helm` (interactive). The router asks `RELEASE_CONFIRM_S3_DELETE=yes` even for a delete that stays local (no `FORCE_DELETE`): the variable opens the verb. The legacy `./sx-helm <chart> delete` keeps the old ungated local delete and the old prompts; the rules of `.claude/settings.json` deny it to a session, and it goes away with `./sx-helm`. `.claude/settings.json` denies, among others, `make delete`, `make sync-push`, `./sx-helm synctos3` and `aws s3 rm` to sessions.
- **Permission model (owner decisions 2026-12-12 and 2026-12-13, ADR-0012, "empty allow"; amended 2026-12-19, P1e: fewer asks, still no allow rule).** `.claude/settings.json` has **no allow rule**: an allow rule with free arguments runs code through shell features (process substitution, redirections with glob targets, quotes inside option names, a crafted `.git` in another directory), so every command that is neither asked nor denied is decided by the auto mode (the owner's `defaultMode`, not a repository setting). It **asks** for a confirmation on, among others (the rest is decided by the auto mode), the release tooling (`make release`, `publish`, `package`, `archive`, `release-oneshot`, the `sx-helm` and `.tools/run` equivalents), every `git push` (plain, behind a wrapper or with an option before the verb), signing and tags (`gpg`, `git tag`, `helm --sign`, tag pushes when written `refs/tags/` or `--tags`), `aws`, Secret reads (`oc get secret` and its case variants, `oc extract`, `oc --raw`, `--server`, `--token`, `--kubeconfig`), cluster writes (`oc` create, apply, delete, patch, annotate, label, set, replace, edit, adm, exec, rsh, debug, cp, scale, rollout; any `kubectl`; `helm install`, `upgrade`, `uninstall`, `--dry-run=server`, `--validate`), `helm push`, `helm plugin`, `helm --post-renderer`, the git forms that write or run code (`git -C`, `config`, `update-ref`, `update-index`, `-c`, `--output`, `--config-env`, `--exec-path`, `--upload-pack`, `--receive-pack`, `--exec`, `ls-remote -u`, `GIT_*` variables, `MAKEFLAGS`), command substitution (`$( )` and backticks); output redirection to a file asks for the usual spellings (`>`, `>>`, `&>`, `tee`); a glob target, `>|` or `>&file` reaches no rule and is decided by the auto mode, like cp and sed -i (`2>&1` stays free). Unanchored asks also catch the destructive families whatever the spelling (an absolute path, a wrapper, `python3 -m awscli`): `aws ... s3 rm`, `mv`, `rb`, `sync` to `s3:`, `s3api delete-*`, `put-*`, `copy-object`, pushes with `--force`, `--mi`, `--de`, `synctos3`, `sync-push`, `routerSyncToS3`, `routerChartDelete`. It **denies** the S3 deletion, overwrite and copy commands (`aws s3 rm`, `sync`, `cp` and `mv` to `s3://`, `aws s3api delete-*`, `put-object`, `copy-object`), the bucket destruction and policy changes (`aws s3 rb`, `aws s3api put-bucket-*`), `aws iam`, `aws codecommit`, `aws configure`, `aws sts assume-role`, the S3 multipart and upload-part calls, `aws s3control` and `aws s3 website`, the GitHub API calls that delete or touch rulesets and refs (`gh api` DELETE, rulesets, git/refs; `gh repo delete`, `gh release delete`), `git send-pack`, `git http-push`, `make delete`, the mirror upload (`sx-helm synctos3` under any path, `make sync-push` and `.tools/run sync-push`), and the `git push` forms that overwrite or delete remote refs, also abbreviated, or that carry a quote or a backslash (`--force`, `--force-with-lease`, `-f`, `--delete`/`--de`, `-d`, a `:ref` or `+ref` refspec, `--mirror`/`--mi`, `--prune`/`--pru`); a combined short option such as `-qf`, `-uf` or `-qd` is not matched (residual: it prompts), also after `git -C` (deny wins); a quoted tag push such as `git push origin "refs/tags/X"` is denied: push tags unquoted. Every asked and denied rule also applies behind a wrapper (`VAR=x`, `env`, `nice`, `timeout`); a subshell or a quoted command is not matched (residual). `Edit` and `Write` are denied on the trusted tooling and metadata (`.tools`, `.claude`, any `.git`, `tests`, `.github`, `.gitlab`, `.gitlab-ci.yml`, `argocd`, `.reposync`, any `CLAUDE.md`, `.mcp.json`, `Makefile`, `sx-helm`, `docs/pgp_keys.asc`, `docs/repos`, `docs/install`, `.readthedocs.yaml`, `mkdocs.yml`, `artifacthub-repo.yml`, `.gitattributes`, `.gitmodules`, `docs/ga.js`, `docs/_config.yml`, `docs/adr`, `.vscode`, `.envrc`, `.devcontainer`, `.pre-commit-config.yaml`, `.githooks`, `platform`); this deny does not cover Bash writers (`cp`, `sed -i`, an interpreter), which the auto mode decides. Machine paths (`env.PATH`) live in the owner's untracked `.claude/settings.local.json`; allow rules in the owner's `~/.claude/settings.json` also apply to this repository and can reopen the forms above, so the owner keeps that list short. Rules match the command a session types, not the commands a script runs inside (the S3 writes of a release go through `awsCmd` and its guards); the robust control is Claude Code's OS-level Bash sandbox in the owner's settings. Since P1e (owner decision of 2026-12-19), `git commit`, `git merge`, `git am`, `git reset`, `git apply`, `git diff --no-index` and `helm --output-dir`, `--set-file` and remote charts are no longer asked: the auto mode decides them (a sandboxed session cannot write `.git`; in the owner's terminal his auto mode decides, so a `git reset --hard` there is his auto mode's call). Residual risk, accepted by the owner: what the auto mode allows runs without a prompt; a push to `master` or `stable` uses the admin credentials of the owner; a push to `devel` deploys through the Argo CD Applications that track it; absolute paths and backslash-escaped names escape the anchored rules (the unanchored asks above remain); a release, a push and a tag each ask. Since P1, every direct call of `.tools/run` asks, whatever the verb; `delete` and `sync-push` are denied right after the router path (plain or quoted), after `make`, after make by path and after `gmake`. Asked, not denied: an obfuscated spelling of these verbs (a quote, a tab or `${IFS}` inside or before the verb, `bash -c "make delete"`). Not matched: the command word spelled otherwise (`ma''ke`), a command held in a variable, an alias, a pipe into xargs, a copy of the router. The controls for these are the credentials that the sandbox hides from sessions, the owner-only variables and the guards of the tooling; tests/security/permissions.sh pins each residual by its spelling, in the lists `RESIDUAL_ASK` and `RESIDUAL_UNMATCHED`. `tests/security/permissions.sh` pins the rule set.
- **Release tags are immutable.** As configured on 2026-12-12 by the owner, GitHub enforces immutable release tags (rulesets on `refs/tags/*.*.*`): a tag is never deleted or moved, by anyone, the owner included, and only the admin role may create one; `master` and `stable` accept pushes from the admin only. A wrong or failed tag that was pushed is never deleted or recreated, locally or on a remote: the fix is to release the charts again at a new version and tag that one. The one tag that a run removes is its own: a signed tag that fails its verification right after the run made it, that was never pushed, when every remote could be read and none has a tag of that name (`releaseTagDropOwn`, owner decision of 2026-12-18); a remote that cannot be read, or that has the name, leaves the tag in place and the owner decides. Check before tagging that the version in `.tools/repo-release`, the highest released version, has not been tagged yet. A refusal from GitHub or GitLab on a push or a tag push means stop and report it to the owner, never work around it. Two paths, one rule (the owner decision of 2026-12-18): `make release-oneshot` creates the tag itself and, when the tag fails its verification, removes its own unpushed local tag (and logs it); the manual `/release-stable` creates the tag by hand and, when it fails the check, keeps it and reports it to the owner, who decides. Neither ever touches a pushed tag.
- **Maintenance branches are protected before they exist (ADR-0014).** `devel-<N>`, `master-<N>` and `stable-<N>` are cut by git commands that the owner types, from an explicit commit, and are pushed only after `make line-check LINE=<N>` has read, on GitHub (the rulesets that apply to the names) and on GitLab (the protected branch patterns that match them), that each of them is protected: a ruleset that is enforced (not `evaluate`) forbids the deletion and the non fast-forward push (and the update of `master-<N>` and `stable-<N>`), with no bypass beyond the admin role, which the output says; on GitLab no force push, and on `master-<N>` and `stable-<N>` push and merge only for no one, maintainers or administrators, no named user, group or deploy key, and an answer that does not say who may unprotect them is NOT VERIFIED. Classic branch protection of GitHub is not read, so a name protected only that way shows NOT PROTECTED. The check is read-only (GET only, no fetch; `git ls-remote` for a branch that is not in the clone), prints the `gh` and `glab` that `PATH` resolves with their versions (the owner's `PATH` decides which program is trusted), fails closed (`NOT VERIFIED` and exit status 3 when the rules cannot be read: no credentials, 403, 404, a network error, an unknown answer), prints no secret, and compares the tooling of each branch with `devel`: only the line variables of `.tools/config` may differ. No target of the Makefile and no router verb creates or pushes a branch.
- **One AWS entry point.** Every call goes through `awsCmd`, which adds `--profile $HELM_REPO_AWSPROFILE` when set (the owner opens the session, MFA included; the tooling never assumes a role).

The owner-only variables (`RELEASE_ALLOW_PATHS`, `RELEASE_UNSIGNED_TAG`, `RELEASE_CONFIRM_S3_DELETE`, `RELEASE_CONFIRM_S3_PUSH`, `INDEX_ALLOW_REMOVE`, `FORCE_DELETE`) are protected by this rule only: the deny list of `.claude/settings.json` does not cover them (residual risk of ADR-0012).

Tests of these guards: `tests/release/` (`explicit-paths.sh`, `signed-tags.sh`, `tag-verify.sh`, `immutable-publication.sh`, `package-signer.sh`), run with fake `aws`, `curl`, `git` pushes and temporary `HOME` and `GNUPGHOME`; nothing reaches S3 or the git remotes.

### Environment variables (cli)

| Variable       | Default | Purpose                                            |
| -------------- | ------- | -------------------------------------------------- |
| `INTERACTIVE`  | `true`  | `false` = skip `read -r` prompts (mandatory in CI) |
| `VERSION`      | `""`    | Force specific version instead of auto-increment   |
| `DESC`         | `""`    | Force release description                          |
| `FORCE_DELETE` | `""`    | release owner only: `yes` = `make delete` also removes the packages of the chart from the bucket (needs `RELEASE_CONFIRM_S3_DELETE=yes`) |
| `RELEASE_ALLOW_PATHS` | `""` | release owner only: files (not directories) that one release may commit besides its own |
| `RELEASE_UNSIGNED_TAG` | `""` | release owner only: `yes` = one unsigned tag, marked UNSIGNED |
| `RELEASE_CONFIRM_S3_DELETE` | `""` | release owner only: `yes` = `make delete` may run (the router refuses it otherwise) and may remove the objects of one chart |
| `RELEASE_CONFIRM_S3_PUSH` | `""` | release owner only: `yes` = `make sync-push` creates the keys of its plan (without it, it only prints the plan) |
| `INDEX_ALLOW_REMOVE` | `""` | release owner only: versions the new index may lose; set by the tool after a confirmed delete, never by a session |

---

## Slash commands (skills)

Defined in `.claude/skills/<name>/SKILL.md` (the commands of `.claude/commands/` became skills). Every skill that signs, publishes, merges, tags or pushes reads
`.claude/skills/_shared/release-rules.md` first: the owner confirms each such command in the session (ADR-0012), the questions come with a recommended answer,
the suggested version is `max(chart version, .tools/repo-release) + 1` and never a tag, and the suggested description is built from the commits of the chart.
Each skill runs `make` targets, never `./sx-helm`. The skills that commit, merge, push, tag, release or publish are run by the release owner in his own terminal session; a sandboxed session that is refused a command prints it and stops.

```
/release-status                (read-only: branch, tree, tags, changed charts by family, lagging pins, next free version)
/chart-check [chart]           (lint, template, conventions, schema, static checks, render comparison with the last tag)
devel → /release-chart [chart] (single chart: bump + package + sign + upload)
      → /release-all           (every changed chart, one repository version; was /release-devel)
      → /publish               (mirror, stable keep-list review, indexes, verification)
           → /release-master   (master holds devel: a check, `make publish` already merged it)
                → /release-stable (merge master→stable + publish + signed tag)
/update-chart-deps  /check-versions  /new-chart  /new-major-line   (opens a release line: maintenance branches of the old line, protection checked first)
/chart-tools                  (README History pruning, dry run first; schema of one chart; writes files, never commits)
/package [chart|all]          (signed local package with the pinned key; no upload, no commit)
```

From `./sx-helm` (removed once the permission rules for the router have been used in a release) to `make` and to the skills:

| `./sx-helm`                                  | `make`                            | Skill                                                                   |
| -------------------------------------------- | --------------------------------- | ----------------------------------------------------------------------- |
| `list`, `version`, `changed-charts`, `<chart> info` | `list`, `version`, `changed-charts`, `info` | `/release-status`                                              |
| `<chart> test`, `lint`                       | `test`, `lint`                    | `/chart-check`                                                          |
| `<chart> schemagen`                          | `schema`                          | `/chart-tools`                                                          |
| `<chart> history-prune`, `history-prune-all` | `history-prune`, `history-prune-all` | `/chart-tools`                                                       |
| `<chart> package`, `package-all`             | `package`, `package-all`          | `/package`                                                              |
| `<chart> release`                            | `release`                         | `/release-chart`                                                        |
| `release-charts`                             | `release-charts`                  | `/release-all`                                                          |
| `release auto`                               | `release-oneshot`                 | none: not the normal path                                               |
| `publish`, `syncfroms3`                      | `publish`, `sync-pull`            | `/publish`                                                              |
| `<chart> publish`                            | `publish-chart`                   | none: `/release-chart` then `/publish`                                  |
| `synctos3`                                   | `sync-push`                       | none: denied to a session, the owner runs it                            |
| `<chart> delete`                             | `delete`                          | none: denied to a session, the owner confirms with `RELEASE_CONFIRM_S3_DELETE` |
| `archive`, `archiveLegacy`                   | `archive`, `archive-legacy`       | none: they belong to the opening of a release line                      |
| `publish-devel`                              | `publish-devel`                   | none: the devel sub-repo is frozen                                      |
| `check-versions`                             | `check-versions`                  | `/check-versions`                                                       |
| `create`                                     | none                              | `/new-chart` is the only path: there is no `create` target              |

`/release-all` is the skill; the make target of that name no longer exists (it fails and names `release-oneshot`).

- `release-charts` (make target) = bump the charts **changed since the latest release tag** (ADR-0001) **without** merging/tagging — safe to run multiple times on devel; `RELEASE_ALL=true` bumps every chart, `make changed-charts` lists the selection
- `release-oneshot` (make target, was `release-all`) = one-shot full flow: bumps (same selection rule, same pin resolution) + merges devel→master→stable + tags + pushes — not the normal path, see "Release flow (all charts, step by step)"

---

## ArgoCD deployment

The pattern of the `cluster-*` charts (one AppProject + three Applications, operator namespace rules, sync-waves, finalizers, `ignoreDifferences`, OLM drift, emergency cleanup) is in `charts/CLAUDE.md`, loaded when working under `charts/`.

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

## cluster-argocd values-app pattern and chaos charts

The `values-app-<chart>.yaml` pattern of `cluster-argocd` and the rules of the krkn based chaos charts are in `charts/CLAUDE.md`. One `values-app-<chart>.yaml` exists per chart with ArgoCD examples (`.tools/generate-values-app.py`).

## Chart security invariants

These hold for every chart and are kept here because they must be known by sessions that do not read `charts/` (reviews, tooling); the details are in `charts/CLAUDE.md`.

- Generic only: no cluster name, cloud identifier, customer or application name in templates, values or examples (leak rule).
- Chaos charts: nothing runs by default, and no scenario shipped by default targets etcd or control plane nodes.
- No custom SCC. Only node level chaos scenarios bind the standard `privileged` SCC, in `privilegedNamespaces`, when enabled.
- Images are pinned by digest where the chaos rules say so; a rolling tag is never pinned by digest.
- ArgoCD waves: every non-relevant flag is set explicitly to `false`, sub-keys included, so that Secrets never leak across waves.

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
