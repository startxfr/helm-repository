---
name: release-status
description: Read-only report on the state of a release - branch, clean tree, devel against origin, last tag, .tools/repo-release, charts changed since the last tag (by group and state), dependents that lag behind a published dependency, and the next free version. Use before any release, or to answer "where are we".
argument-hint: ""
---

# release-status

Report where the repository stands before a release. It writes nothing to the working tree and asks nothing (the optional fetch only updates the
remote-tracking references in `.git`). Every fact comes from a command run now.

Read `.claude/skills/_shared/release-rules.md` first for the version rule and the family names.

## Steps

1. **The facts, from one read-only target.** `make status` prints, without writing anything and without the network (it runs git without replace objects, optional locks, external diff or textconv): the branch and
   the tree, the work branch against origin (as of the last fetch), the last tag (the highest exact tag of the line, whether or not devel contains it), `.tools/repo-release`, the next free version (the next one that is
   not a tag of THIS clone and that no release commit of a chart set, a reverted one included) and, for each group (core, cluster, example, chaos), how many charts there are, how many changed since the last tag and in which state: `pending` (the last commit that touched the chart is not a release
   commit that set its Chart.yaml to its version: a docs commit after a release makes the chart pending again, it changed since its release, and it is not a release state), `release commit made` (it does not say that the upload succeeded) or `published` (in the committed index, as of the last `make publish`); then the open batch (the rows of the committed file `.tools/release-batch`: the charts released so far), the charts `released-not-published` (a release whose version the committed index of the line does not serve, for example a single-chart release that failed; never tagged: it is the HIGHEST version that a release commit set for the chart among the versions that are not above `.tools/repo-release`, anywhere in the history (merges included), whatever its Chart.yaml says now, and the committed index of the line of THAT version does not serve it (a release commit has the subject `[chart/<name>] <old> → <new> : ...` that the tool writes, changed Chart.yaml and holds that version there; a release commit above `.tools/repo-release` is a row of the open batch or an anomaly and hides nothing below it); the commits made after it, a docs commit, a hand edit to any version, a revert and a reapply included, do not hide it; limits: only the charts changed since the last tag are examined; a release made without the subject that the tool writes and a renamed chart are not seen; a `git revert` of the release commit ends the listing (`.tools/repo-release` goes back) but leaves the commit in the history, so its version is never used again (the next free version skips it, a release of the chart at that version is refused before the bump); a release commit whose Chart.yaml does not parse and a shallow clone stop `make status` (exit 2)) and, for the base `VERSION=<V>` (default: the next free version), the computed set: each wave, its version and its charts. `make status GROUP=<group>` limits it to one group. Quote it. `make version` prints the console, oc and helm versions; the router runs with `KUBECONFIG=/dev/null`, so oc reaches no cluster.
2. **The remotes (optional).** Offer `git fetch --multiple origin gitlab` (it updates remote-tracking references only) and then
   `git rev-list --left-right --count origin/devel...devel` (behind, ahead), because `make status` reports the state of the last fetch.
3. **Lagging pins.** `make changed-charts` prints the charts changed since the last tag, then the dependents pinned on an older version than the published one (ADR-0006), with the version to exceed.
4. **Stable keep-list.** `git status --short .tools/stable-keep.txt`; `make stable-keep` is NOT run here (it writes the file). Say whether the list is committed; the publish refuses a list that is out of date.
5. Report, in the language of the user:

```
Branch        : devel, clean | N change(s) | not on devel
devel / origin: ahead A, behind B
Last tag      : <tag>   repo-release: <version>   next free version: <version>
Changed       : core C1, cluster C2, example C3, chaos C4  (list the names)
Lagging pins  : <chart: dependency pins X, Y is published> ... | none
Open batch    : <the released rows of .tools/release-batch> | none      Released, not published: <chart version> | none      Blocking: <what stops a release now> | nothing
Suggested next: /release-chart <chart> | /release-all | /release-type <group> | /publish | /chart-check <chart>
```

Do not run `make preflight` here: it queries S3. Offer it.
