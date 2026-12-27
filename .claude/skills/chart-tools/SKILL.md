---
name: chart-tools
description: Maintenance of the chart files that a tool writes - prune the History table of one README or of every README (a dry run first, the number of README files that would change, the real run only after the owner agrees), or regenerate values.schema.json of one chart. Writes files of the working tree only, never commits, never touches S3.
argument-hint: "[history|schema] [chart]"
disable-model-invocation: true
---

# chart-tools

Run the tools that rewrite a file of a chart: the README History pruning (`HISTORY_*` in `.tools/config`, "README History pruning" in CLAUDE.md) and the values schema
generator. Both write files of the working tree and nothing else: no commit, no S3, no tag. Arguments: `$ARGUMENTS` (an action, then a chart).

Read `.claude/skills/_shared/release-rules.md` first.

A session may run it: it needs no signature and no upload. It still starts only when the user asks (`disable-model-invocation`), because it rewrites files.
The result is left uncommitted for the owner to review and commit.

## Steps

1. **Starting point.** `git status --short` is printed to the owner. Files already changed are not touched by this skill, but say which README or schema
   is already modified before you rewrite it.
2. **Action.** If `$ARGUMENTS` does not name one, ask with `AskUserQuestion` (the first option is the recommended one and says why):
   - "History of one chart" (Recommended after a release of that chart);
   - "History of every chart" (after a batch of releases);
   - "Schema of one chart" (after a new key in `values.yaml`).
3. **Chart.** For the actions on one chart, take the chart from `$ARGUMENTS`, or list the most recently changed ones
   (`git log -n 60 --name-only --format= -- charts | cut -d/ -f2 | awk '!seen[$0]++' | head -8`) and ask. The chart directory must exist.

## History of one chart

1. **Dry run.** `make history-prune CHART=<name> DRY_RUN=yes` writes nothing. It prints `<name>: <before> -> <after> rows` and, with the rows
   it would drop, `dropped:` and their versions. Show both lines.
2. **Confirmation.** If `before` equals `after`, say that there is nothing to do and stop. Otherwise show the exact command and wait for the owner to confirm it.
3. **Run.** `make history-prune CHART=<name>`. It rewrites `charts/<name>/README.md` only.
4. **Copy.** The copy `docs/charts/<name>.md` must equal the README (`make static` checks it): show `cp charts/<name>/README.md docs/charts/<name>.md` and
   run it after the owner confirms. Then `make static` and quote every line that is not `ok`.
5. **Report** the rows before and after, `git diff --stat` of the two files, and that nothing is committed.

## History of every chart

1. **Dry run first, always.** `make history-prune-all DRY_RUN=yes` writes nothing. Count the charts whose line has a different `before` and `after`
   (`<name>: 31 -> 25 rows`), and list the ten with the most dropped rows. Print: "N README files would change out of M charts".
2. **Wait for the owner.** If N is `0`, stop. Otherwise show the exact command and the count N, and wait for the owner to confirm in this session.
   A confirmation of the dry run is not a confirmation of the real run.
3. **Run.** `make history-prune-all`. It rewrites `charts/*/README.md` only. A line `ERROR dependency version(s) dropped` or a failed chart is
   reported with its name and the README is left as the tool wrote it for the owner to look at: never retry by another command.
4. **Copies.** For each chart whose README changed (`git diff --name-only -- 'charts/*/README.md'`), the copy in `docs/charts/` must equal it: show the
   list of `cp` commands once, run them after the owner confirms, then `make static`.
5. **Report** N, the files that changed (`git status --short | wc -l`), the `static` result, and that nothing is committed. Suggest the commit subject
   `[docs] update: prune the README History tables`.

## Schema of one chart

`make schema CHART=<name>` OVERWRITES `charts/<name>/values.schema.json` with the one generated from `values.yaml` (`helm schema-gen`, ADR-0003).

1. **Refuse hand-written schemas, before anything runs.** Read `SCHEMA_HANDWRITTEN` in `.tools/config` (and `.claude/KNOWN_ISSUES.md`): a chart named there (today `unifai`) is never
   regenerated; the tool itself refuses it too, and writes nothing. Say why and stop. Then look at the schema that the chart has (`git show HEAD:charts/<name>/values.schema.json`):
   if it carries `description`, `enum` or `additionalProperties` keys that `helm schema-gen` does not write, say so and ask the owner whether to go on: the generated file replaces
   it, and what it loses is only in git history.
2. **Plugin.** `helm plugin list` must show `schema-gen`. If it does not, say so and stop: a session never installs a plugin. (The tool also stops in that case and leaves the schema as it was.)
3. **Confirmation.** Show the exact command and the schema file that it overwrites; wait for the owner to confirm it.
4. **Run.** `make schema CHART=<name>`: the schema is generated aside and put in place only when the generator succeeded and wrote something; the exit status is the generator's.
   Then `git diff --stat charts/<name>/values.schema.json` and `make schema-check`. Show the lines that the diff removes, and whether the schema still validates the
   default values (`make test CHART=<name>`).
5. **Report** what changed and that nothing is committed. To undo, the owner restores the file from git.

Never edit `.tools`, `.github` or `tests` to make a result pass. A refused command is printed and not run another way.
