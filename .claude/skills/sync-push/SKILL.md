---
name: sync-push
description: Owner only - plan, then push to S3 the package pairs (<chart>-<X.Y.Z>.tgz and its .tgz.prov) of the local mirror that the bucket lacks (make sync-push). The plan is read-only; keys are created only when the owner sets RELEASE_CONFIRM_S3_PUSH to yes. Never replaces or deletes. A session is refused.
argument-hint: ""
disable-model-invocation: true
---

# sync-push

Push to the bucket the package pairs of the local mirror `.reposync` that the bucket lacks. Only these keys are ever pushed: `<repo>/<chart>-<X.Y.Z>.tgz` and `.tgz.prov` for `stable`, `devel` and the lines configured in `.tools/config`, as a pair, after the checks:

- the `.prov` is one clearsigned message, signed by the pinned key, and its signed text names the sha256 of its package, with the chart name and version of that package;
- the `stable` and the line copies are byte-identical, and a copy already on the bucket is compared with the bucket object (a copy that cannot be compared is refused);
- the digest matches the entry of the committed index (`docs/repos/<repo>/index.yaml` at HEAD) when that version is indexed;
- `.tools/config` and `docs/pgp_keys.asc` are the committed ones, or nothing is pushed.

An index file, any other file, a symbolic link and a half pair are never pushed: they are listed as left out. The two files the mirror holds on purpose, `.dummy` and `<repo>/artifacthub-repo.yml`, are printed as ignored and not counted. Nothing is replaced and nothing is deleted.

Arguments: `$ARGUMENTS` (none expected).

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in a plain shell outside any Claude Code session. The rules of `.claude/settings.json` deny `make sync-push` and the same verb of the router, and ask on any command that names `RELEASE_CONFIRM_S3_PUSH`; they apply to every Claude Code session of this repository, the owner's included. A session runs steps 1 and 2 only; steps 3 to 6 are refused in any session and are the owner's, in a plain shell: the session prints the commands of those steps for the owner. A session whose command is refused prints the exact command, says that it was refused, and stops; it never works around the refusal and never asks a peer session to run it.

## Steps

1. **Starting point.** `git branch --show-current` and `git status --short` are printed. The owner says why the push is needed.
2. **Mirror.** `make sync-pull` downloads the bucket into `.reposync` (it needs the owner's AWS credentials, which the sandbox of a session hides: a session whose command fails for that reason stops, and the owner runs it). It writes nothing to S3 and deletes no local file, but a local file that is newer than the served one is kept: the mirror can differ from the bucket. The plan checks every key anyway, so nothing is assumed equal. Quote what it printed.
3. **Plan, read-only (the owner, in a plain shell).** `make sync-push` without `RELEASE_CONFIRM_S3_PUSH` set to yes prints the plan and creates nothing: a `create` line for each pair the bucket lacks (the stable copy before the line copy, a package before its `.prov`), a `left` line with its reason for each file that is not pushed, and the ignored files. Quote every `create` line, every `left` line and the ignored files.
4. **Confirmation.** The owner reads every line. A `left` line is not pushed: the owner decides what to do with it, and the reason is in the line. A `create` line under a repository the owner has frozen (`14`, or any other line the owner has frozen) is never confirmed: there is no frozen list in the tool yet (SG1), so the tool does not refuse it and the owner's reading is the only check. Wait for the owner to confirm the `create` lines.
5. **Run.** The owner sets `RELEASE_CONFIRM_S3_PUSH` to yes for this run only, and runs `make sync-push` in a plain shell, outside any Claude Code session. Through `make` the router runs with `INTERACTIVE` false, so no typed confirmation runs: `RELEASE_CONFIRM_S3_PUSH` set to yes is the only tool gate, and the owner's reading of the plan in step 4 is the process, not a check by the tool. It needs the owner's AWS credentials: without them the run stops before any write. Each key is created with the conditional write of a release, and the first failure stops the run.
6. **Report.** Quote the plan lines, the result of each created key, and every `not created` or `left` line verbatim, with its reason. The exit status is 1 when anything is left out or fails, and 0 only when nothing is left out: read the lines, not only the status.

This skill never pushes an index. To change an index, use `/publish` (`make publish` makes the indexes). To change what the bucket serves in other ways, use `/publish` or `/release-chart`.
