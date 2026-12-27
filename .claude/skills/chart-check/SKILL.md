---
name: chart-check
description: Check one chart before a release - helm lint and template, README conventions, schema drift, the repository static checks, and a render comparison with the last release tag. Suggests the charts changed most recently when no chart is given.
argument-hint: "[chart]"
---

# chart-check

Run the checks a chart must pass before it is released. Everything here is read-only or writes local files only (no S3, no commit).
Arguments: `$ARGUMENTS`

Read `.claude/skills/_shared/release-rules.md` first.

## Steps

1. **Chart.** If `$ARGUMENTS` names a chart, check that `charts/<name>` exists. Otherwise list the charts changed most recently:
   `git log -n 60 --name-only --format= -- charts | cut -d/ -f2 | awk '!seen[$0]++' | head -8`, and ask with `AskUserQuestion` (the
   most recent first, "(Recommended)"). Also offer "every changed chart" (`make changed-charts`).
   Then `make info CHART=<name>` prints its name, version, description and appVersion (read-only).
2. **Lint and render:** `make test CHART=<name>` (helm lint and helm template with the default values). A chart that renders nothing by default
   is normal for `cluster-*` charts; say so instead of reporting a failure. On the whole tree, `make lint-all` runs `helm lint` on every chart and
   `make test-all` runs the template and the lint of `make test` for each one: neither runs a dependency update, so neither changes a file.
3. **README conventions:** `make conventions CHARTS=<name>`.
4. **Schema:** `make schema-check` (values keys missing from the schemas; it checks every chart, report the lines of this one).
5. **Repository checks:** `make static` (JSON schemas, `docs/charts` copies, spelling, internal pins lower than the chart version).
6. **Against the last release:** take the last tag (`git for-each-ref --sort=-v:refname --count=1 --format='%(refname:short)' 'refs/tags/[0-9]*'`) and run
   `make render-compare REF=<tag> CHARTS=<name>`. A difference is expected when the chart changed: show its summary and ask whether it is
   what the change is meant to do. Say that version labels are ignored.
7. **Report** one line per check with its result, then what to do next:
   - everything passes: `/release-chart <name>`;
   - something fails: the first failing line and the file to edit. Never fix by editing `.tools`, `.github` or `tests`.

If a check cannot run (no network for `helm dependency update`, a tool missing), say which and do not call the chart checked.
