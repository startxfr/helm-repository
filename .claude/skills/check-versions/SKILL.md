---
name: check-versions
description: Audit version consistency of the chart documentation - targetRevision in the README and docs copy, the last History row, and the docs/charts copy - and fix the mismatches the owner accepts. Read-only until a fix is confirmed.
argument-hint: "[--fix] [chart]"
disable-model-invocation: true
---

# check-versions

Review the version consistency of the documentation of the charts. Arguments: `$ARGUMENTS` (`--fix` applies the fixes after one confirmation,
a chart name limits the audit to that chart).

Read `.claude/skills/_shared/release-rules.md` first. The audit is read-only; `--fix` rewrites README files and their `docs/charts/` copies, so the user starts this skill, the
model does not. A fix is left uncommitted.

## Steps

1. **Repository checks first.** `make static`: it already proves the `docs/charts` copies, the spelling and that every pin is lower than its chart
   version. Quote any `FAIL` line.
2. **Reference versions.** For every chart (or the one named):
   `grep -H '^version:' charts/<chart>/Chart.yaml`.
3. **Three checks per chart**, read-only:
   - `targetRevision`: `grep -n 'targetRevision: [0-9]' charts/<chart>/README.md docs/charts/<chart>.md`; every line that is alone on its line
     (an Argo CD example) must say the chart version. A sentence that contains the words is not touched.
   - History: the last row of the table (`grep -E '^\| [0-9]+\.[0-9]+\.[0-9]+' charts/<chart>/README.md | tail -1`) names the chart version.
   - Copy: `cmp -s charts/<chart>/README.md docs/charts/<chart>.md`.
4. **Report** one line per chart that differs: `chart | version | targetRevision | History | copy`, and say how many are consistent.
5. **Fix.** If everything is consistent, stop. Otherwise ask with `AskUserQuestion` ("fix all (Recommended)", "one chart", "none"), unless `--fix` was
   given. Fix with the editing tools, not with `sed -i` over many files:
   - a stale `targetRevision` line: edit that line in the README, then copy the README to `docs/charts/<chart>.md`;
   - a copy that differs or is missing: copy the README over it (`cp charts/<chart>/README.md docs/charts/<chart>.md`).
   Never add a History row yourself: its description must say what changed. Report the chart and ask the owner for the sentence.
6. **Summary:** what was fixed, what is fine, and the History rows that need an owner sentence. Remind that a fixed README of an already released
   chart only reaches the docs after the next release of that chart, and that the files are left uncommitted for review.
