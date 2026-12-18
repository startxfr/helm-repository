# ADR-0014 Version scheme, release lines and maintenance

- Status: accepted (2026-12-13). The owner read it in the release lead's session and decided on 2026-12-13, as relayed by the release lead
  (`kubeVersion`: minimum only, decision 6; the rest accepted as written). The quality reviewer and the security reviewer gave their GO
  on the patch of sha256 8f7ba98a4a89d8c18a9a81e7c55d99193fcd9cad0041fd823c4bb0583a8b2fff, committed as 39cf41b5bf
- Deciders: the owner, with the release lead
- Numbering: 0007 to 0013 belong to the security ADRs (distribution channels, release permissions...), held in a separate patch and not yet
  in the tree. ADR-0012 (permission model, owner decision of 2026-12-12) is cited here from that series; until it is committed, its text is
  the "Permission model" paragraph of `CLAUDE.md`.
- Refines: [ADR-0006](0006-internal-pins-previous-published-version.md) (a pin stays in the same `MAJOR.MINOR`; the rounds by level
  apply to the first release of every new `MAJOR.MINOR`)

## Context

The chart version is `MAJOR.MINOR.PATCH` and the MAJOR follows the OpenShift minor: line 21 is OCP 4.21 (`21.3.x`, Kubernetes 1.34).
Until now a single line was published at a time and `.tools/config` (`STABLE_MAINRELEASE`, `STABLE_SUBRELEASE`) described it. Two things change:

- the next line is 22 (OCP 4.22) and line 21 must stay patchable for security while consumers move;
- OpenShift 5 exists, and "5.x" cannot be written as a MAJOR without breaking the order of the versions: `5 < 21`.

Facts used here (Red Hat documentation, read on 2026-12-13 through a web search; the exact GA dates were not verified on the lifecycle page):

| OpenShift | Kubernetes | Source |
| --------- | ---------- | ------ |
| 4.21 | 1.34 | the repository today (`appVersion` 4.21.x) |
| 4.22 | 1.35 | OpenShift Container Platform 4.22 release notes, "based on Kubernetes 1.35 with CRI-O" |
| 5.0 | 1.36 | OpenShift Container Platform 5.0 release notes and the announcement of OpenShift 5, "Kubernetes 1.36"; generally available in early November 2026 (5.0.1 of 2026-11-09, from the same search). Red Hat announces a 3 year major cadence and Extended Life Cycle releases from 5.2 |

## Decision

1. **MAJOR is the OpenShift release.** For OpenShift 4.N the MAJOR is `N` (21 for 4.21, 22 for 4.22). From OpenShift 5 on, the MAJOR is
   `100 x the OpenShift major + the OpenShift minor`: 500 for 5.0, 501 for 5.1, 512 for 5.12, 600 for 6.0. The order of the versions stays the
   semver order: `21 < 22 < 500 < 501 < 600`. A tool never assumes a MAJOR of two digits.
2. **MINOR is the compatibility wave inside a line.** It is bumped for a breaking change or for a realignment of the operator channels.
   **At the opening of a line the MINOR starts at the OpenShift z-stream of the moment** (the habit: 18.11, 19.23, 20.14, 21.3), not at 0
   (owner answer of 2026-12-13): the first release of line 22 is `22.<z-stream of 4.22>.0`. `new-major-line` reads it, it does not write 0.
3. **PATCH is the atomic change**: one chart or one class of charts, released alone (ADR-0001).
4. **Lines.** Line 22 (OCP 4.22) opens with the wave of the 22 plan: `22.<z-stream of 4.22>.0` (decision 2) for the charts without internal dependency, then the
   levels in rounds (ADR-0006). Line 21 goes into **security-only maintenance**. OpenShift 5.0 is already generally available (early
   November 2026, see the table): line 500 opens after the opening of line 22, at the date the owner chooses, with an optional prerelease
   `500.0.0-ec.N` on the `devel` repository only.
5. **Maintenance branches.** `devel` carries the newest line. Each maintained older line gets `devel-<N>`, `master-<N>` and `stable-<N>`,
   named by the chart MAJOR (`devel-21`...), each with its own `.tools/config` (`WORK_BRANCH`, `MASTER_BRANCH`, `STABLE_BRANCH`,
   `STABLE_MAINRELEASE`). The guards of phase 0 do not change: a release only runs from the `WORK_BRANCH` of its line. A security fix is made on
   the newest line and ported by cherry-pick. The branches of line 21 are cut just before the 22 series is applied to `devel`. The old
   `devel-4.11` to `devel-4.16` branches are not reused.
   - **Protection first.** The branch rules of GitHub (the ruleset that restricts `master` and `stable` to the owner) and of GitLab name
     `master` and `stable` only: `master-<N>`, `stable-<N>` and `devel-<N>` would accept any push, a non fast-forward push and a deletion.
     Giving the new branches the same protection as `master`, `stable` and `devel` on both platforms (a pattern such as `master-*`
     and `stable-*`, or an extended list) is a **precondition of cutting them**: no maintenance branch is pushed before it. The platform
     settings are the owner's. The tag rules (`*.*.*`) already cover the tags of lines 21 and 500.
   - **Same tooling on every line.** Only the line variables of `.tools/config` differ between lines. `.tools/`, `sx-helm`, the `Makefile`,
     `tests/security` and the permission rules are the same on every maintained line: a fix of a guard or of the tooling is ported to every
     maintained line first, and a check (batch B10) compares the tooling of each maintenance branch with `devel`. A maintenance branch with
     older tooling would release with weaker guards.
   - **Publication of two lines.** Read the Docs builds the documentation from `master`, and users install from the index served on S3 and
     committed under `docs/repos/<N>/index.yaml` (and `docs/repos/stable/index.yaml`). The branch that commits the index of line `<N>` is
     `master-<N>` (the `master` of the newest line commits `stable` and its own `release-<N>`); a line never rewrites the index of
     another line. The index guard (no version lost, phase 0 of the security work, WP-0002) runs against the served index of each repository before every
     publish, so one line's publish cannot drop the versions of the other.
6. **Protection between lines.** Every line sets a **minimum** `kubeVersion` and **no maximum** (owner decision of 2026-12-13):

   | Line | OpenShift | Kubernetes | `kubeVersion` |
   | ---- | --------- | ---------- | ------------- |
   | 21 | 4.21 | 1.34 | `>=1.30.0-0` |
   | 22 | 4.22 | 1.35 | `>=1.30.0-0` |
   | 500 | 5.0 | 1.36 | `>=1.36.0-0` |

   Why no maximum:
   - consumers already run line-21 charts on OpenShift 4.22 (reported by the owner for a La Suite platform on OCP 4.22 with `cluster-argocd`
     21.3.474, not checked by the reviewers): a `<1.35` bound would make the next 21.3.x security fix impossible to install there;
   - Helm enforces `kubeVersion` when it renders a release: `helm template --kube-version 1.36.0` of a chart bounded `<1.35.0-0` fails with
     "chart requires kubeVersion" (tested with Helm 3.19). Install, upgrade and template share that render step in the Helm source; an upgrade on a
     cluster was not tested. If it holds, a maximum would leave every chart of a cluster unable to sync right after an OpenShift upgrade,
     until each chart is released again.

   The separation between lines rests on the `release-<N>` repositories (the READMEs point users to the repository of their line, not to
   `stable`) and on `stable`, which receives a line only when it is generally available; a prerelease stays on `devel`. The minimum of line 500
   keeps its charts off a cluster older than Kubernetes 1.36.

7. **Skills.** The release commands become skills, one per use, each with a description; those that release, publish, tag, merge or push
   set `disable-model-invocation: true`. That setting only stops the model from invoking the skill by itself; it does not guard the
   commands the skill runs, which the permission settings (ADR-0012) and the release guards govern. Owner confirmations and `RETIRED_CHARTS` apply to all of them.

   | Skill | Use |
   | ----- | --- |
   | `release-chart` | patch release of one chart |
   | `release-type` | patch release of a batch of charts by waves, named `release-type` and `GROUP=` (owner decision of 2026-12-18: the first draft of this table used another name and another parameter): `GROUP=all`, `core`, `cluster`, `example` or `chaos` (core is project, operator, sxapi, unifai; cluster, chaos with the umbrella, example); each chart is released one version above its highest dependency released in the same batch, and at V (the base) when it has none, because a pin is strictly below the version of its chart (ADR-0006); a publication between two waves; the open batch is the committed file `.tools/release-batch`, written in the release commit of the first wave and removed by `make release-close` in the commit that writes `.tools/repo-release`; `make release-close` accepts exactly the computed set and writes the highest version of the batch in `.tools/repo-release`, a group never does, and a single-chart release writes its own version in its release commit (rules approved by the owner on 2026-12-18) |
   | `release-all` | patch release of every chart |
   | `new-minor-wave` | a new MINOR in a line, in rounds by level |
   | `new-major-line` | opens line 22 or 500, with the maintenance branches (5) and the `kubeVersion` minimum (6); replaces `new-major-release`, which describes a CI that no longer exists |
   | `promote-stable` | merges and pushes; the signed tag is made by the owner and verified against the pinned fingerprint `RELEASE_TAG_SIGNKEY` (`VALIDSIG` equal to the pin, keyring built from `docs/pgp_keys.asc` only), as the release tooling does; a plain `git verify-tag` accepts any key trusted in the local keyring and is not enough |
   | `check-versions`, `new-chart`, `update-chart-deps` | kept |

   `release-devel`, `release-master` and `release-stable` are folded into this set.

## Consequences

- Tools that assume a MAJOR of two digits, or compare versions as strings, are wrong from line 500: batch B10 adds a check for it.
- `.tools/config` becomes per line; the tooling reads the line from the branch it runs on. A release from another branch than the
  `WORK_BRANCH` of its line is refused (phase 0 guard).
- Two lines are published in parallel: consumers pin a `release-<N>` repository and a `MAJOR.MINOR.x` range (ADR-0004); a move from line 21 to 22 is
  a decision of the consumer.
- The Kubernetes versions above come from a search of the Red Hat documentation, not from the cluster; the `kubeVersion` minimum of 21, 22 and 500
  must be checked against the release notes before each line opens.
- Without a maximum, nothing in a chart stops line 21 from being installed on a newer platform: the repository a consumer pins (`release-<N>`)
  is the only separation.

## Not decided here

- The OKD variants, the 4.22 operator channel alignment (patches after the opening) and the dates of the lines (22 and 500).
