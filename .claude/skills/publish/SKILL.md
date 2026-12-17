---
name: publish
description: Publish what a release uploaded - refresh the local mirror, regenerate and review the stable keep-list, regenerate the stable and release-N indexes, then verify what is served (consumer pins, packages, digests). Asks the owner before the publish.
argument-hint: "[version] [charts]"
disable-model-invocation: true
---

# publish

Make the packages of a release visible in the Helm indexes, then check that they are served. Arguments: `$ARGUMENTS` (optionally the released version,
then the released charts, for the verification).

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

## What `make publish` does today

It regenerates the `stable` and the `release-<N>` indexes from the local mirror, refuses an index that would lose or change a served version
(`.tools/index-guard.py`), uploads the packages first and the index last, commits the index files on `devel`, **merges `devel` into `master`** and
pushes both to `origin` and `gitlab`. Say it before the owner confirms: it is more than "regenerate an index".

## Steps

1. **Starting point.** `git branch --show-current` is `devel` and `git status --short` prints nothing. An uncommitted file stops the publish (the tool also refuses to run off `devel`).
   After `git fetch --multiple origin gitlab`, list what the publish will push: `git log --oneline origin/devel..devel` and `git log --oneline gitlab/devel..devel` for `devel`, and
   `git log --oneline origin/master..devel` for what `master` will gain by the merge, and say that a push of `devel` is deployed by the Argo CD Applications that track it. The owner
   reads the lists before the confirmation of step 4.
2. **Mirror.** `make sync-pull` (downloads into `.reposync`, writes nothing to S3). A mirror that lacks a served version stops the publish.
3. **Keep-list.** The stable index serves only the versions of `.tools/stable-keep.txt`. Run `make stable-keep`:
   - it stops and names the packages to restore when a version pinned by an Application, or a dependency of a kept version, is missing from the
     `stable` mirror: report them to the owner, who restores them in the mirror (from the quarantine of the prune, or with a `sync-pull`) and then rerun;
   - otherwise it rewrites the list. Show `git diff --stat .tools/stable-keep.txt` and `git diff .tools/stable-keep.txt`: the lines starting with `-`
     are the versions that leave the stable index, the lines with `+` the ones that enter. The owner reviews them and commits the file. A session
     does not commit it unless the owner asks in this session and the commit is confirmed.
4. **Confirmation.** Print the command, the versions that enter and leave, and the merge into `master`; wait for the owner to confirm `make publish`.
5. **Publish.** Run `make publish`. It stops at the first repository that refuses (the stable index first, then release-N): a stale mirror, a keep-list that is not
   committed or out of date, or an index that would lose a version. Nothing after the refused one is uploaded, committed, merged or pushed. Report that message, never work around it
   (`INDEX_ALLOW_REMOVE` is the owner's).
6. **Verify.** `make postflight` (the versions that consumers pin are still served with the same digest). When the released version and charts are known
   (`$ARGUMENTS`, or `.tools/repo-release` and `make changed-charts`), run `make verify VERSION=<version> CHARTS="<charts>"`: the packages answer
   HTTP 200, the version, the dependencies, the pins, the digest and the content are right. Quote every line that is not `ok`.
7. **Report** what was published, what the checks say, and the next step: `/release-master` is now a check only, because `make publish` already
   merged `devel` into `master`; `/release-stable` promotes `master` to `stable` and creates the signed tag.
