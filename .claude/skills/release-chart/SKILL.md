---
name: release-chart
description: Release one chart on devel - suggests the chart (most recently changed), the next version (never one that is already used) and a description built from the commits, then bumps Chart.yaml, adds the History row, packages, signs and uploads it, and hands over to /publish. Asks the owner before each signing or publishing command.
argument-hint: "[chart] [version] [description]"
disable-model-invocation: true
---

# release-chart

Release a single Helm chart. Arguments: `$ARGUMENTS` (a chart name, then optionally a version, then optionally a description).

Read `.claude/skills/_shared/release-rules.md` first: it holds the confirmation rules (ADR-0012), the version rule and the description rule.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

## Steps

1. **Starting point.** `git branch --show-current` must print `devel`; `git status --short` must print nothing. If not, stop and say why: a release
   commits only the files it writes and stops on any other change. The owner reviews and commits first.
2. **Chart.** Take the first word of `$ARGUMENTS` if it names `charts/<name>`. Otherwise list the charts changed most recently
   (`git log -n 60 --name-only --format= -- charts | cut -d/ -f2 | awk '!seen[$0]++' | head -8`), mark those that changed since the last tag
   (`make changed-charts`), and ask with `AskUserQuestion`.
3. **Checks.** Offer `/chart-check <name>` if it was not run in this session. Do not release a chart that does not lint.
4. **Version.** Read `grep '^version:' charts/<name>/Chart.yaml` and `.tools/repo-release`. Suggest `max(chart version, repo-release)` plus one patch,
   after checking with `git rev-parse -q --verify refs/tags/<version>` that the result is not a tag. If `make changed-charts` lists this chart among the lagging dependents, the
   version must be above the version it names: say so and suggest that one. Use the second word of `$ARGUMENTS` if it was given, after checking
   it is `X.Y.Z` and not already a tag. Ask with `AskUserQuestion` (recommended first, then "another"): a version that is not above `.tools/repo-release` is refused by the tool, so the next patch of the chart alone is not offered.
5. **Description.** Build 1 to 3 candidates as the description rule says and ask. Use the rest of `$ARGUMENTS` if it was given. Never "Improve ... options".
6. **Summary and confirmation.** Print:

   ```
   Chart        : <name>
   Version      : <current> → <new>
   Description  : <description>
   Command      : make release CHART=<name> VERSION=<new> DESC="<description>"
   It bumps Chart.yaml and the README History row, resolves the internal pins on the published versions below <new>, signs the package with the
   pinned key and uploads it (a published object is never replaced). It writes a run log. It also writes <new> in `.tools/repo-release`, in the same release commit, after it has
   checked that <new> is above the COMMITTED value and is not a tag here, on origin or on gitlab (a remote that cannot be read stops it, before anything is bumped). It refuses to run while a batch by waves is open.
   ```

   Wait for the owner to confirm this exact command.
7. **Release.** Run the command. If it fails, report the first `ERROR` line of its output and the run log path. Do not run it again with another form. If it fails AFTER its release commit (the package or an upload),
   nothing restores `.tools/repo-release`: it stays at the failed version, which is never tagged. `make status` then prints the chart as `released-not-published`, and `/release-stable` and `make release-close` refuse while it is there. A file of that version already in the mirror (a package or its provenance file, in `.reposync/stable` or in the line directory), or a mirror directory that is missing, is a symbolic link or cannot be searched, read and written (`.reposync`, `.reposync/stable` or the directory of the line: the first release of a new line needs `.reposync/<N>` first), stops the release BEFORE the bump (`nothing bumped`): the version is not spent, and the owner looks at that file or creates the directory with `mkdir` (`make sync-pull` does not create the directory of a new line). A version that a release commit of the chart already set (a failed release, or one that was reverted: a revert leaves the commit in the history) is refused the same way: the version of a release is never used again, release the chart at another version (`make status` prints the next free one). **Never revert the release commit of a failed release**: after a failed upload the stable pair of that version may be in the bucket without the pair of the line, nothing lists it once the revert has put `.tools/repo-release` back, `make publish` does not refuse it and the stable index would serve the package of a release that was reverted; the retry above, at a new version, gives a good version but does not remove the half one: until `make publish` checks the pair of a version, a half pair stops EVERY `make publish` (rule 4 of `make stable-keep` keeps every stable-only version) and the owner decides. Offer the retry that the
   tool prints (`make release CHART=<name> VERSION=<next>`), never the same version again. After a success, say the line that the tool prints: `make verify VERSION=<new> CHARTS=<name>` is run after `/publish` and before any tag.
8. **Next.** The package is on S3 but not in the indexes yet. Offer `/publish`, which refreshes the mirror, regenerates the stable and release
   indexes, and verifies what is served. Report the time per step that the release printed.
