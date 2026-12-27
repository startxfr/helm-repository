---
name: package
description: Build a signed local package (.tgz and .prov) of one chart or of every chart with the pinned key, to inspect or install it before a release. Names the scope first (one chart or all), signs only with the pinned key, uploads nothing, commits nothing. The release owner runs it in his own terminal session.
argument-hint: "[chart|all]"
disable-model-invocation: true
---

# package

Build the package of a chart as a release would, without releasing: dependencies resolved, package signed with the pinned key, signer checked.
Nothing is uploaded, bumped, committed, tagged or pushed. Arguments: `$ARGUMENTS` (a chart name, or `all`).

Read `.claude/skills/_shared/release-rules.md` first.

**Who runs it:** the release owner, in his own terminal session. A session whose sandbox refuses a command (a commit, a merge, a push, a tag, a release, a signature) prints the exact command, says that it was refused, and stops: it never works around the refusal and never asks a peer session to run it.

It signs, so it follows the rule of the signing key. The package is signed by `helm package --sign`, which selects a key by its user id (`SXHELM_SIGN_KEY`) and reads the
passphrase from the file that `.tools/config` names: no one types it, and a session never reads, prints or stores that file or that passphrase and never uses another key.
What the tooling guarantees is the check after the signature: it verifies the signer of the `.prov` file against the key pinned in `.tools/config` (`RELEASE_TAG_SIGNKEY`, public
key `docs/pgp_keys.asc`) with gpgv and deletes a package that another key signed, so only a package signed by the pinned key is kept. (This skill does not run the check of the
signing keyring that a release runs before it bumps anything.) What stops a session is the permission prompt on `make package` and the sandbox, which hides the GnuPG keys.

## Steps

1. **Scope.** Name it before anything runs. If `$ARGUMENTS` is a chart name, check that `charts/<name>` exists. If it is `all`, say how many charts it is
   (`make list`). If it is empty, ask with `AskUserQuestion`: the chart changed most recently (Recommended, from
   `git log -n 60 --name-only --format= -- charts | cut -d/ -f2 | awk '!seen[$0]++' | head -8`), another chart, or "every chart".
2. **What it does.** Say it plainly: `helm dependency update` for the chart (the packages of the dependencies are downloaded), then `helm package --sign`,
   then the signer check. The files are written in `charts/` next to the chart directories: `<name>-<version>.tgz` and `<name>-<version>.tgz.prov`. They are
   ignored by `.gitignore` and never committed. The dependency update also rewrites `charts/<name>/Chart.lock` and `charts/<name>/charts/*.tgz`: git ignores both, so
   they do not show in `git status`, but they change on disk. The version is the one of `Chart.yaml`: this is not a release, nothing is bumped.
3. **Signing check.** `make package` refuses to run when signing is not enabled in `.tools/config` or the pinned fingerprint is missing: report that message
   and stop. Never unset a variable or edit the configuration to get past it.
4. **Confirmation.** Show the exact command and wait for the owner to confirm it in this session:

   ```
   make package CHART=<name>        or        make package-all
   ```

5. **Run.** For `all`, run it in the background with its output in a log file under `TMPDIR` (it depends on the dependencies of each chart); never pipe it through `head`.
   `make package-all` goes on after a chart that fails: read the output for `ERROR` lines and list every chart that failed with its first `ERROR` line.
6. **Report** the files written (`ls -l charts/*.tgz charts/*.tgz.prov`, the chart and version of each), the line `signed by <fingerprint>` of each package, and the
   failures. Name the exact files that were written (`charts/<name>-<version>.tgz` and `charts/<name>-<version>.tgz.prov`, one pair per package): `.gitignore` ignores them, so `git status` does not show them, and a release builds its own packages. The owner removes the pairs he does not want with `rm` on those exact names; a session never uses a glob to delete.
