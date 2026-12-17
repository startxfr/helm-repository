---
name: update-chart-deps
description: Re-pin the internal dependencies of the charts on the latest published versions - lists the dependents that lag behind (project, operator, sxapi, cluster-rbac, chaos-*), suggests the version each must be released at, and releases them one at a time. Asks the owner before each release and the publish.
argument-hint: "[--dry-run] [--family core|cluster|example|chaos]"
disable-model-invocation: true
---

# update-chart-deps

Re-pin the internal dependencies of the charts (ADR-0006). Arguments: `$ARGUMENTS`

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

## The rule

A pin on a chart served by this repository bucket is the highest version of that chart already published in the index of its `repository` (same
`MAJOR.MINOR`), strictly lower than the version of the chart that carries the pin. It is never equal to it, or the chart cannot be rebuilt before
its dependency is published. The release resolves the pins; never edit a `version:` of a dependency by hand, never pin a version that is not published
(publish the dependency first, in a release of its own).

## Steps

1. **Arguments.** `--dry-run` only lists. `--family` is one of `core`, `cluster`, `example`, `chaos` and keeps only the dependents of that family.
2. **Starting point.** `git branch --show-current` is `devel`, `git status --short` prints nothing, and `make static` prints no `FAIL` (every pin is
   already lower than its chart version). If it fails, stop: the tree is in the state of an unfinished release.
3. **The dependents that lag.** `make changed-charts` prints, after the changed charts, one line per pin that is behind:
   `<chart>: <dependency> pins <pin>, <B> is published: release <chart> at a version above <B>`. Group them by family and print the list. With
   `--dry-run`, stop here.
4. **Plan.** For each dependent, the version is the patch above `<B>` (and above the chart's own version, and not a tag). Suggest the description
   "Pin <dependency> on <B>" and ask with `AskUserQuestion` whether to release all of them, a family, or one. Say how many charts it is.
5. **Confirmation, then one release per chart:** `make release CHART=<name> VERSION=<version> DESC="Pin <dependency> on <B>"`. Each release is shown with its exact command and
   confirmed by the owner on its own, in this session (the shared rules: one confirmation covers one command, never several). A failed chart is reported with its first `ERROR`
   line and the others continue after their own confirmation. Never release a dependent before the dependency it must take is published.
6. **Publish.** Offer `/publish` with the list of released charts and versions.

## Known issues

- A full run takes a long time (dependency downloads): run it in the background with its output in a log file, never pipe it through `head`.
- A dependency that was never published (a new chart) has no version to pin: publish it alone first, then release its dependents.
- At the first release of a new OpenShift minor no version of the same `MAJOR.MINOR` is published yet: release the charts that have no internal
  dependency first (see `/new-major-release`).
