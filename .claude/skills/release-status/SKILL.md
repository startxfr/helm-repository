---
name: release-status
description: Read-only report on the state of a release - branch, clean tree, devel against origin, last tag, .tools/repo-release, charts changed since the last tag (by family), dependents that lag behind a published dependency, and the next free version. Use before any release, or to answer "where are we".
argument-hint: ""
---

# release-status

Report where the repository stands before a release. It writes nothing to the working tree and asks nothing; `git fetch origin` only updates the
remote-tracking references in `.git`. Every fact comes from a command run now.

Read `.claude/skills/_shared/release-rules.md` first for the version rule and the family names.

## Steps

1. Branch and tree:
   - `git branch --show-current` (a release runs on `devel`);
   - `git status --short` (a release stops on any change);
   - `git fetch origin` then `git rev-list --left-right --count origin/devel...devel` (behind, ahead).
2. Versions:
   - `git for-each-ref --sort=-v:refname --count=3 --format='%(refname:short)' 'refs/tags/[0-9]*'` (the three latest tags);
   - `cat .tools/repo-release`.
   - Next free repository version: the patch above the higher of the two that no tag uses (`git rev-parse -q --verify refs/tags/<version>` prints nothing).
3. What a release would take: `make changed-charts`. It prints the charts changed since the last tag, then the dependents pinned on an older
   version than the published one (ADR-0006). Group the charts by family from their names:
   - core: `project`, `operator`, `sxapi`, `unifai`;
   - cluster: `cluster-*`;
   - example: `example-*`;
   - chaos: `chaos` and `chaos-*`.
   Say if a core chart changed: it must be released and published before the charts that pin it.
4. Stable keep-list: `git status --short .tools/stable-keep.txt` and `make stable-keep` is NOT run here (it writes the file). Say whether the
   list is committed; the publish refuses a list that is out of date.
5. Report, in the language of the user:

```
Branch        : devel, clean | N change(s) | not on devel
devel / origin: ahead A, behind B
Last tag      : <tag>   repo-release: <version>   next free version: <version>
Changed       : core C1, cluster C2, example C3, chaos C4  (list the names)
Lagging pins  : <chart: dependency pins X, Y is published> ... | none
Blocking      : <what stops a release now> | nothing
Suggested next: /release-chart <chart> | /release-all | /publish | /chart-check <chart>
```

Do not run `make preflight` here: it queries S3. Offer it.
