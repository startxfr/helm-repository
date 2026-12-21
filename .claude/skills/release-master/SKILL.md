---
name: release-master
description: Promote devel to master - verifies that devel is clean, pushed and published, merges devel into master when /publish did not, pushes master to origin and gitlab, and returns to devel. Asks the owner before the merge and the push.
argument-hint: ""
disable-model-invocation: true
---

# release-master

Promote `devel` to `master`. No argument: the version is the one of `.tools/repo-release`, already bumped by `/release-all` or `/release-chart`.

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

Today `make publish` (see `/publish`) already merges `devel` into `master` and pushes both. So this skill is mostly a check; it merges only when
`master` is behind `devel`.

## Steps

1. **State.** `git branch --show-current` is `devel` (otherwise ask before `git checkout devel`), `git status --short` prints nothing, and
   `git fetch --multiple origin gitlab` then `git rev-list --left-right --count origin/devel...devel` and the same with `gitlab/devel` show no unpushed commit. If there are unpushed
   commits, list them (`git log origin/devel..devel --oneline`) and ask before `git push origin devel` and `git push gitlab devel`. Never force. The same two commands for
   `master`: `master` must equal `origin/master` and `gitlab/master` before anything is merged into it; a difference stops the skill and the owner decides.
2. **Version.** Read `.tools/repo-release`. After a batch by waves it is written by `make release-close` (the last step of `/release-type`): `make status` must print `open-batch: none` and `released-not-published: none`, otherwise stop and name the command that is missing (`make release-close VERSION=<the highest version>`, or `/publish`).
3. **Is master behind?** `git rev-list --count master..devel`.
   - `0`: master already holds devel. Say so, and go to step 6. Nothing to merge.
   - more than `0`: continue.
4. **Confirmation.** Print the version, the number of commits that master lacks, and the two commands below. Wait for the owner to confirm each.
5. **Merge and push.**

   ```bash
   git checkout master
   git merge devel --no-edit -m "chore: merge devel into master for release <version>"
   git rev-parse master^{tree} devel^{tree}     # the two lines must be identical, otherwise STOP and push nothing, then git checkout devel
   git push origin master
   git push gitlab master
   git checkout devel
   ```

   A merge conflict stops here: `git merge --abort`, report the files, and leave the resolution to the owner. The conflicts of the generated
   `docs/repos/*/index.yaml` are resolved by the next publish.
6. **Report** the version, whether master already held devel, and the next step: `/release-stable`.

The propagation to the `master-4.x` branches is retired (decision of 2026-11-19): do not do it, say so if asked.
