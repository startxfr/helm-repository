---
name: release-type
description: Release a batch of charts by dependency waves - each chart one version above its highest dependency of the batch, V when it has none - from make status (the computed set), make release-charts GROUP= VERSION=V, a make publish between waves, until the batch is complete, then make release-close. Asks before each signing, publishing or committing command.
argument-hint: "[all|core|cluster|example|chaos] [base version] [description]"
disable-model-invocation: true
---

# release-type

Release a batch of charts, wave by wave. A pin is strictly BELOW the version of the chart that carries it and resolves on the PUBLISHED index (ADR-0006): a dependency and its dependent cannot share a
version, and the dependent cannot be released before the dependency is published. So each chart is released **one version above its highest dependency released in the same batch, and at V when it has none**
(V is the base of the batch). Charts at the same version make a wave. On the real tree a full release has 3 waves over its 95 charts (V: 17 charts, V+1: 74, V+2: 4; `example-chaos` is retired and never in a batch), so 3 versions and 3 publications; a small batch has 1 or 2.
The groups (core: `project`, `operator`, `sxapi`, `unifai`; cluster: `cluster-*`; example: `example-*`; chaos: `chaos`, `chaos-*`) only narrow which charts of a wave one run releases. A retired chart
(`RETIRED_CHARTS`) is never selected. Arguments: `$ARGUMENTS` (a group or `all`, then the base version, then a description, each optional).

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

A run never writes `.tools/repo-release`: the highest version of the batch is written once, by `make release-close`, when the batch is complete, and in the same commit the batch file `.tools/release-batch` (written by the first wave) is removed. While that file exists the batch is open: a plain `make release-charts`, `make release-oneshot` and `make release CHART=` refuse to run, and every run checks the file against a fresh computation (exit 2 on an inconsistency). A commit on a chart of an open batch, a docs commit included, locks every path: the owner abandons the batch with one commit that sets `.tools/repo-release` to the highest version that is RELEASED (CLAUDE.md, Abandoning a batch): what is released and not published is then listed by `make status`, and is published (`/publish`) or released again before the next batch and before any tag. Never edit either file by hand.

## Steps

1. **Starting point.** `git branch --show-current` must print `devel` (otherwise stop, never switch branches silently) and `git status --short` must print nothing. `make status` names an open batch (`open-batch:`): continue it with its base V, or close it with
   `make release-close`. A line `released-not-published:` that is not `none` (a release whose version the committed index does not serve) stops the skill: the tool refuses to open a batch while one exists (`released and not published: <chart version>. Publish them first (make publish), or release them again`), so the owner publishes it (`/publish`) or releases that chart again first, and `make status` must print `released-not-published: none` before this skill goes on. An exit 2 that names `.tools/release-batch` or a Chart.yaml version above `.tools/repo-release` is quoted and never worked around.
2. **Base version.** V is given, never guessed: the `next-free-version` of `make status`, unless a batch is already open (the line `batch-file: base X, highest Y, ...` of `make status` is the source of truth: use its base X, never a version worked out from the versions of its charts). Use the second word of `$ARGUMENTS` when it is
   `X.Y.Z`. Fetch both remotes first (`git fetch --multiple origin gitlab --tags`): the next free version only knows the tags of THIS clone; the tool checks every version of the batch against the local tags and both remotes at each run.
3. **The computed set.** Run `make status VERSION=<V>` and show its `computed set` lines: for each wave its version and its charts, with the state of each. Ask the owner to confirm the batch (`AskUserQuestion`: "Release this batch at base V" recommended,
   "Another base", "Only a group"). `make changed-charts` lists the dependents whose pin lags. A `status` that stops with exit 2 (a duplicate key of `.tools/config`, a dependency cycle, an internal dependency that is not a chart, a chart
   outside the four groups, an index that differs from HEAD) is quoted and never worked around.
4. **Description.** Suggest 1 to 3 candidates built as the shared rules say from the commits of the charts of the wave since their last release, and ask. A generic description is dropped from the README History: do not leave one.
5. **Preflight (optional).** Offer `make preflight` (read-only: pins published, schema, ArgoCD examples, contract and pin tests) and quote every line that is not `ok`.
6. **One wave.** Show the exact command and wait for the owner to confirm it:

   ```
   make release-charts GROUP=<all|core|cluster|example|chaos> VERSION=<V> DESC="<description>"        (add RELEASE_ALL=true when the batch is every chart)
   ```

   It releases the lowest INCOMPLETE wave of the whole batch (the charts of the group in it whose in-batch dependencies are published: a group never goes above a wave that another group has not released), each at its computed version, skips what is released, and prints what waits and for what.
   About 2.7 minutes per chart on the last full release; it can be resumed. Run it in the background with its output in a log file under `TMPDIR`; report progress from the log when asked, never poll in a loop. Report the
   charts released, the failed ones (the first `ERROR` line of each), the run log and its time-per-step summary. If it releases nothing, say why from its lines (`wait:` names the dependency that is not published).
7. **Publish.** Hand over to `/publish` (mirror, keep-list, indexes, verification): the next wave needs this one in the index. Then run step 6 again with the same command, until it prints that the batch is complete. Between two runs
   nothing else is released: a `make release CHART=` is refused while the batch is open.
8. **Close the batch.** When the command says that the batch is complete, show the command and wait for the owner to confirm it:

   ```
   make release-close VERSION=<the highest version of the batch>
   ```

   The highest version is the one that the last wave carries (`highest:` in the computed set). The tool accepts exactly the computed set, writes `.tools/repo-release`, removes `.tools/release-batch` and commits those two files together on `devel` (`[release] bump all charts to <version>`); it then prints one `make verify VERSION=<v> CHARTS="<charts of v>"` per version of the batch.
   It refuses a version that is not above the current one or is a tag (locally or on a remote), a chart above it, a chart that is not released and published at its computed version, an in-batch pin that is not the version
   released in the batch, a wrong pin, another change of the tree, or another branch: quote its message and never work around it.
9. **Next.** `/release-master`: the close commit is on `devel` only, so master is behind it and the skill merges it; then `/release-stable`, which runs the verifications that the close printed and tags the version of `.tools/repo-release`.
