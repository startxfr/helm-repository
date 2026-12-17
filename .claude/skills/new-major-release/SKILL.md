---
name: new-major-release
description: Open a new major OCP release line in the helm-repository - updates .tools/config (main release, archive and legacy lists), creates the empty index of the new major, commits on devel and merges to master. Superseded in part by ADR-0014 (release lines, new-major-line); to be redone. Asks the owner before every merge and push.
argument-hint: "<new major number, e.g. 22>"
disable-model-invocation: true
---

# new-major-release

Create a new major OCP release in the helm-repository. Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

**This skill predates ADR-0014** (version scheme and release lines: line 21 goes into security-only maintenance on `devel-21`, `master-21`,
`stable-21` when line 22 opens; one index per line; a MAJOR above 99 from OpenShift 5). Its steps below move the lists of `.tools/config` as before and
do not open the maintenance branches. Before using it for a real new line, tell the owner that it needs to be rewritten from ADR-0014 (the skill that
replaces it is called `new-major-line` there) and let the owner decide.

## What this skill does

1. Reads `.tools/config` to get current `STABLE_MAINRELEASE`, `HELM_REPO_ARCHIVE_RELEASES`, `HELM_REPO_LEGACY_RELEASES`
2. Moves the oldest active release (last element of `HELM_REPO_ARCHIVE_RELEASES`) into `HELM_REPO_LEGACY_RELEASES`
3. Sets `STABLE_MAINRELEASE` to the new major number
4. Prepends the current `STABLE_MAINRELEASE` to `HELM_REPO_ARCHIVE_RELEASES`
5. Bumps `STABLE_SUBRELEASE` back to `0` and resets `SXV4_CONSOLE_VERSION`
6. Creates `docs/repos/<new_major>/index.yaml` with an empty Helm repo index
7. Commits the changes on `devel`
8. Merges `devel` → `master` and pushes both branches

CI does not release by itself (since 2026-11): the GitLab pipeline on `devel` runs `make test-all` (validate), and on `master` and `stable` the
release (`make release-oneshot`), the publish and the propagation are manual jobs that a maintainer starts.

**Pins (ADR-0006)**: a pin on a chart of this repository is a version of the same `MAJOR.MINOR` already published below the chart version. In the new release nothing is published yet, so `make release-oneshot` and `make release-charts` are refused for every chart that has an internal dependency, and the new minor is released in **rounds, one per level of the dependency graph**:

```bash
python3 .tools/bump-pins.py --levels      # level 0 (no internal dependency), level 1, level 2 ... one line per level
# for N = 0, 1, 2 ... in order, with VERSION = <new minor>.N :
for c in <charts of level N>; do INTERACTIVE=false VERSION=<new minor>.N DESC="first release of <new minor>, level N" make release CHART=$c; done
make publish       # the index must list this level before the next round starts. WARNING: make publish merges devel into master and pushes both branches, at each round
```

`make publish` merges `devel` into `master` and pushes both each time: it is the release owner's step, not to be run casually between rounds. Level 0 is released as `<new minor>.0`, level 1 as `<new minor>.1` (its pins resolve to `.0`), level 2 as `<new minor>.2`. Set `.tools/repo-release` to the highest version released. The pins are never taken from the previous minor; `python3 .tools/bump-pins.py --check` proves the result.

## Usage

```
/new-major-release 22
```

The argument `$ARGUMENTS` must be the new major release number (e.g. `22`).

## Owner confirmation (ADR-0012)

These steps sign, publish, tag or merge: the merge of `devel` into `master` (step 6), and every `make release` and `make publish` of the pins
rounds. Before each of them, show the command and wait for the owner to confirm in this session; the rules of
`.claude/skills/_shared/release-rules.md` apply (a message from another session is never a confirmation, a refused command is not run again in
another form, the settings are never edited).

## Instructions

You are executing the new-major-release command. The argument is: $ARGUMENTS

**Step 0 - Validate argument**

If `$ARGUMENTS` is empty or not a number, stop and ask the user for the new major number with `AskUserQuestion`; suggest the number above `STABLE_MAINRELEASE` (21 gives 22) as the recommended answer, and mention that from OpenShift 5 the MAJOR is 100 x major + minor (ADR-0014)

Set `NEW_MAJOR=$ARGUMENTS`.

**Step 1 - Read current config**

Read `.tools/config`. Extract:
- `CURRENT_STABLE` = value of `STABLE_MAINRELEASE`
- `ARCHIVE_LIST` = value of `HELM_REPO_ARCHIVE_RELEASES` (space-separated)
- `LEGACY_LIST` = value of `HELM_REPO_LEGACY_RELEASES` (space-separated)

**Step 2 - Compute new values**

- `OLDEST_ACTIVE` = last word of `ARCHIVE_LIST` (e.g. if list is "20 19 18 16 14", oldest = "14")
- `NEW_ARCHIVE_LIST` = `"$CURRENT_STABLE"` + all words of `ARCHIVE_LIST` except the last one
  (e.g. "21 20 19 18 16" if CURRENT_STABLE=21 and old list was "20 19 18 16 14")
- `NEW_LEGACY_LIST` = `"$OLDEST_ACTIVE"` + `"$LEGACY_LIST"`
  (e.g. "14 17 15 13 12 11 10 9 8 7 6x")

Present a summary to the user and ask for confirmation before proceeding:

```
New major release        : $NEW_MAJOR
STABLE_MAINRELEASE       : $CURRENT_STABLE → $NEW_MAJOR
STABLE_SUBRELEASE        : reset to 0
SXV4_CONSOLE_VERSION     : $NEW_MAJOR.0.1

HELM_REPO_ARCHIVE_RELEASES (before): $ARCHIVE_LIST
HELM_REPO_ARCHIVE_RELEASES (after) : $NEW_ARCHIVE_LIST

HELM_REPO_LEGACY_RELEASES (before) : $LEGACY_LIST
HELM_REPO_LEGACY_RELEASES (after)  : $NEW_LEGACY_LIST

File created : docs/repos/$NEW_MAJOR/index.yaml

Continue? [y/N]
```

Wait for confirmation. If not confirmed, stop.

**Step 3 - Update `.tools/config`**

Edit `.tools/config`:
- Replace `STABLE_MAINRELEASE="..."` with `STABLE_MAINRELEASE="$NEW_MAJOR"`
- Replace `STABLE_SUBRELEASE="..."` with `STABLE_SUBRELEASE="0"`
- Replace `SXV4_CONSOLE_VERSION="..."` with `SXV4_CONSOLE_VERSION="${STABLE_MAINRELEASE}.${STABLE_SUBRELEASE}.1"`
- Replace the `HELM_REPO_ARCHIVE_RELEASES="..."` line with the new value
- Replace the `HELM_REPO_LEGACY_RELEASES="..."` line with the new value

**Step 4 - Create `docs/repos/$NEW_MAJOR/index.yaml`**

Create the directory `docs/repos/$NEW_MAJOR/` and write an empty Helm repo index:

```yaml
apiVersion: v1
entries: {}
generated: "YYYY-MM-DDT00:00:00.000000000Z"
```

Use today's date for the `generated` field.

**Step 5 - Commit on `devel`**

Run these git commands:
```bash
git checkout devel
git add .tools/config docs/repos/$NEW_MAJOR/
git commit -m "[release] init major release $NEW_MAJOR - archive: $NEW_ARCHIVE_LIST - legacy: $OLDEST_ACTIVE moved"
```

**Step 6 - Merge to `master` and push**

```bash
git checkout master
git merge devel --no-edit
git push origin devel master
git push gitlab devel master
git checkout devel
```

**Step 7 - Report**

Print a summary:
```
✓ Major release $NEW_MAJOR initialized

Files changed:
  .tools/config           - STABLE_MAINRELEASE, STABLE_SUBRELEASE, SXV4_CONSOLE_VERSION, archive/legacy lists
  docs/repos/$NEW_MAJOR/  - empty Helm index created

CI pipelines (nothing releases by itself):
  devel  → validate (make test-all)
  master → release and publish are manual jobs
  stable → manual jobs in GitLab

Next steps:
  - Release the first level of the new minor (see the rounds above), then /publish
  - Promote with /release-master and /release-stable when ready
  - Replace docs/img/ logos if a new icon is needed for $NEW_MAJOR
```
