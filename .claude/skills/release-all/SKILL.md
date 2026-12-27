---
name: release-all
description: Release every chart changed since the last tag (or every chart) on devel as one repository release - suggests the next free version and a description, bumps, packages, signs and uploads, writes .tools/repo-release, and hands over to /publish. Asks the owner before each signing or publishing command.
argument-hint: "[version] [description]"
disable-model-invocation: true
---

# release-all

Release all the charts that changed, with one version, on `devel`. It does not merge to master, does not tag and does not publish the indexes.
Arguments: `$ARGUMENTS` (optionally a version, then a description).

Read `.claude/skills/_shared/release-rules.md` first.

This skill runs the target `release-charts`. The target `release-all` of the Makefile does not exist any more: it fails and names `release-oneshot`, which
merges, tags and pushes in one go and is not the normal path.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

## Steps

1. **Starting point.** `git branch --show-current` must print `devel` (otherwise stop, never switch branches silently) and `git status --short`
   must print nothing. While a batch by waves is open (`make status`: `open-batch:`) the target refuses to run: continue that batch with `/release-type`. A chart that is released and not published (`make status`: `released-not-published:`) is not left out of this run: a plain run releases it again at the new version, like every chart changed since the last tag (the failed version is never reused). `make release-close` and the tag refuse while a chart is still listed, so publish (`/publish`) before either.
2. **What it takes.** Run `make changed-charts` and group the names by family (core: `project`, `operator`, `sxapi`, `unifai`; cluster; example;
   chaos). Say how many charts it is and whether a core chart changed. **Stale pins:** this run releases every chart at ONE version, so a pin resolves on the version of its dependency that was PUBLISHED before the run: a dependency
   changed in this batch does not reach its dependents (ADR-0006). When the list holds a dependency (`project`, `operator`, `sxapi`, `cluster-rbac`, ...) together with charts that depend on it, say so and recommend `/release-type`, which releases the batch by
   waves; `make changed-charts` also prints the dependents whose pin lags. Ask with `AskUserQuestion`:
   - "only the changed charts (Recommended)", the default of `make release-charts`;
   - "every chart" (`RELEASE_ALL=true`), for a new OpenShift release or a change of the shared tooling.
3. **Version.** The repository version is `.tools/repo-release`. Suggest the patch above the higher of it and the last tag, after checking with
   `git rev-parse -q --verify refs/tags/<version>` that it is not a tag. Use the first word of `$ARGUMENTS` when it is `X.Y.Z`.
4. **Description.** Suggest 1 to 3 candidates (what the batch is: "Align every chart on the repository release X", "Security fixes of the 21.3.4xx
   wave", or built from `git log --format=%s <last tag>..HEAD`) and ask. The default of the tool is generic and the README History drops it, so
   do not leave it.
5. **Preflight.** Offer `make preflight` (read-only: the pins are published, the schema, the ArgoCD examples, the contract and pin tests). Run it when
   the owner agrees and quote every line that is not `ok`; a failure is reported, and the owner decides whether to release.
6. **Summary and confirmation.** Print the chart count, the version, the description and the command:

   ```
   make release-charts VERSION=<version> DESC="<description>"            (add RELEASE_ALL=true for every chart)
   ```

   Say that it takes hours (about 2.7 minutes per chart on the last full release), that it can be resumed (a chart already released at this
   version is skipped), and that nothing is merged, tagged or pushed. Wait for the owner to confirm the exact command.
7. **Run in the background** with its output in a log file under `TMPDIR`. Report progress from the log when asked, never poll in a loop.
8. **Report** the charts released, the failed ones (the first `ERROR` line of each), the run log path and its time-per-step summary.
9. **Next.** Offer `/publish` (stable and release indexes, then the verification), then `/release-master`.
