#!/usr/bin/env bash
# Tests (no network, no cluster, nothing written) of the skills of .claude/skills: every skill has a valid frontmatter whose name is its directory, every
# `make <target>` that a skill runs is a target of the Makefile, a skill that writes to S3, signs, merges, tags or pushes reads the shared rules and
# cannot be started by the model, and the files hold no personal path, no old entry point and no French. Usage: tests/release/skills.sh
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
command -v python3 >/dev/null 2>&1 || { echo "FAIL python3 is not installed"; exit 1; }
exec python3 -I - "$ROOT" <<'PY'
import glob, os, re, sys
import yaml

root = sys.argv[1]
PASS = FAIL = 0


def check(ok, msg):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + msg)
    else:
        FAIL += 1
        print('FAIL ' + msg)


makefile = open(os.path.join(root, 'Makefile')).read()
targets = set(re.findall(r'^([a-z][a-z-]*):', makefile, re.M))
run = open(os.path.join(root, '.tools/run')).read()
verbs = set(re.search(r'^VERBS="(.*?)"', run, re.S | re.M).group(1).replace('\\\n', ' ').split())
skills = sorted(glob.glob(os.path.join(root, '.claude/skills/*/SKILL.md')))
check(len(skills) >= 11, 'the skills exist (%d)' % len(skills))
check(not os.path.exists(os.path.join(root, '.claude/commands')), 'the old .claude/commands directory is gone: the commands became skills')
shared = os.path.join(root, '.claude/skills/_shared/release-rules.md')
check(os.path.isfile(shared), 'the shared rules file exists')
check(not os.path.exists(os.path.join(root, '.claude/skills/_shared/SKILL.md')), 'the shared rules file is not itself a skill')

FILE_WRITERS = {'check-versions', 'chart-tools'}   # rewrite files of the working tree only: not started by the model, read the shared rules
WRITERS = {'release-chart', 'release-all', 'release-type', 'publish', 'release-master', 'release-stable', 'update-chart-deps', 'new-major-line', 'package', 'sync-push'}
names = set()
for f in skills:
    d = os.path.basename(os.path.dirname(f))
    text = open(f, encoding='utf-8').read()
    m = re.match(r'---\n(.*?)\n---\n', text, re.S)
    check(m is not None, '%s: has a frontmatter' % d)
    if not m:
        continue
    meta = yaml.safe_load(m.group(1))
    names.add(d)
    check(meta.get('name') == d, '%s: name is the directory name' % d)
    check(isinstance(meta.get('description'), str) and 40 < len(meta['description']) < 400, '%s: has a description of a usable length' % d)
    check(set(meta) <= {'name', 'description', 'argument-hint', 'disable-model-invocation'}, '%s: only known frontmatter keys, and no allowed-tools (the permission model has no allow rule)' % d)
    prose = {'sure', 'it', 'the', 'a', 'no', 'that', 'this', 'nothing-here'}
    used = set(re.findall(r'\bmake ([a-z][a-z-]*)', text)) - prose
    check(used <= targets, '%s: every make target it runs exists (%s)' % (d, ', '.join(sorted(used - targets)) or 'all of %d' % len(used)))
    check(used <= verbs | {'help'}, '%s: and is a verb of .tools/run' % d)
    if d in WRITERS:
        check(meta.get('disable-model-invocation') is True, '%s: only the user can start it (it signs, publishes, merges, tags or pushes)' % d)
        check('.claude/skills/_shared/release-rules.md' in text, '%s: reads the shared rules' % d)
        check('**Who runs it:** the release owner' in text, '%s: says who runs it (the release owner, in his own terminal session)' % d)
    if d == 'sync-push':
        check('never works around the refusal' in text and '**Who runs it:** the release owner, in a plain shell' in text and 'ask on any command that names `RELEASE_CONFIRM_S3_PUSH`' in text and 'the forms that set' not in text,
              'sync-push: says that a session never works around the refusal, that the owner runs it in a plain shell, and that the variable is asked on, not denied')
    if d in FILE_WRITERS:
        check(meta.get('disable-model-invocation') is True, '%s: only the user can start it (it rewrites files)' % d)
        check('.claude/skills/_shared/release-rules.md' in text, '%s: reads the shared rules' % d)
    check('./sx-helm' not in text and 'sx-helm ' not in text, '%s: does not call the legacy entry point' % d)
    check(not re.search(r'/home/|~/\.|\bhelm-hachley\b|\bhelm-security\b|\bhelm-quality\b', text), '%s: no personal path and no name of an agent' % d)
    check(not re.search(r"\b(Quel|Continuer|Fichier créé|Nouvelle release)\b", text), '%s: no French' % d)
    check(not re.search(r'make release-all\b|release-devel|publish-devel', text), '%s: no removed or frozen target' % d)
    check(not re.search(r'git (push|checkout|merge|tag)[^\n]*(--force|-f\b|--delete)', text), '%s: no forced push and no deletion of a ref' % d)
    check(not re.search(r'RELEASE_ALLOW_PATHS=|RELEASE_UNSIGNED_TAG=|RELEASE_CONFIRM_S3_DELETE=|RELEASE_CONFIRM_S3_PUSH=|INDEX_ALLOW_REMOVE=|FORCE_DELETE=', text),
          '%s: never sets an owner-only variable' % d)

check('sync-push' in names, 'sync-push: the owner-only skill for make sync-push exists (it is checked as a writer)')
rules = open(shared, encoding='utf-8').read()
check('ADR-0012' in rules and 'never' in rules and 'owner' in rules, 'the shared rules state the confirmation rule')
check('When a command is refused, print it exactly' in rules and 'helm` 3.19' in rules, 'the shared rules say who runs the commands and name the helm version that is tested')
check('bind EVERY Claude Code session of this repository' in rules and 'in a plain shell, outside any Claude Code session' in rules and '`git commit`, `git merge` and `git reset` are decided by' in rules and 'The other commands of these skills are asked' not in rules,
      'the shared rules say that the deny rules (make sync-push, make delete) bind every session, the owner included, and that git commit, merge and reset are decided by the auto mode, so the confirmation in the session is their control')
check(all(v in rules for v in ('RELEASE_ALLOW_PATHS', 'RELEASE_UNSIGNED_TAG', 'RELEASE_CONFIRM_S3_DELETE', 'INDEX_ALLOW_REMOVE', 'FORCE_DELETE')), 'the shared rules name the five owner-only variables')
referenced = set(re.findall(r'(?<![\w-])/([a-z][a-z-]+)\b', ''.join(open(f, encoding='utf-8').read() for f in skills)))
check(not (referenced & {'release-devel', 'new-major-line'} - {'new-major-line'}), 'no skill hands over to a skill that does not exist')
check(all(n in names or n not in ('release-chart', 'release-all', 'publish', 'release-master', 'release-stable', 'chart-check', 'release-status') for n in referenced),
      'the skills a skill hands over to exist')

rt = open(os.path.join(root, '.claude/skills/release-type/SKILL.md'), encoding='utf-8').read()
rtf = rt.replace('\n', ' ')
check('make status VERSION=<V>' in rt and 'make release-charts GROUP=<all|core|cluster|example|chaos> VERSION=<V> DESC="<description>"' in rt and 'make release-close VERSION=<the highest version of the batch>' in rt, 'release-type runs make status, make release-charts GROUP= VERSION=V and make release-close')
check(rt.index('**Base version.**') < rt.index('**The computed set.**') < rt.index('**Description.**') < rt.index('**One wave.**') < rt.index('**Publish.**') < rt.index('**Close the batch.**'), 'release-type asks the base, shows the computed set, asks the description, releases a wave, publishes, then closes')
check('one version above its highest dependency released in the same batch, and at V when it has none' in rtf and 'strictly BELOW the version of the chart that carries it' in rtf, 'release-type states the rule of the waves and why')
check('3 waves over its 95 charts (V: 17 charts, V+1: 74, V+2: 4; `example-chaos` is retired and never in a batch)' in rtf and '3 versions and 3 publications' in rtf and 'V+1: 75' not in rtf, 'release-type gives the number of waves and publications on the real tree, the retired chart left out')
check('the batch file `.tools/release-batch`' in rtf and 'in the same commit' in rtf and 'abandons the batch with one commit' in rtf and 'released-not-published:' in rtf and 'one `make verify VERSION=<v> CHARTS="<charts of v>"` per version of the batch' in rtf, 'release-type says what the batch file is, how it ends, and what the owner does when it cannot go on')
check('lowest INCOMPLETE wave of the whole batch' in rtf and 'a group never goes above a wave that another group has not released' in rtf, 'release-type releases the lowest incomplete wave of the whole batch')
check('Then run step 6 again with the same command, until it prints that the batch is complete' in rtf and 'a `make release CHART=` is refused while the batch is open' in rtf, 'release-type publishes between waves and runs the same command again until the batch is complete')
check('A run never writes `.tools/repo-release`' in rtf and 'accepts exactly the computed set' in rtf, 'release-type says that only release-close writes repo-release, from the computed set')
check('every chart outside core, dependent or not' not in rtf and 'core at V' not in rtf, 'release-type has no trace of the abandoned rule of core and the groups above it')
check('the tool checks every version of the batch against the local tags and both remotes at each run' in rtf, 'release-type says that every version is checked against the tags and both remotes at each run')
check('Publish them first (make publish), or release them again' in rtf and 'refuses to open a batch while one exists' in rtf and rt.index('refuses to open a batch while one exists') < rt.index('**Base version.**'), 'release-type stops on released-not-published before the base, with the words of the tool')
check('sets `.tools/repo-release` to the highest version that is RELEASED' in rtf and 'released AND published' not in rtf and 'is published (`/publish`) or released again before the next batch and before any tag' in rtf, 'release-type says that the abandon commit sets repo-release to the highest RELEASED version and what follows')
check('the line `batch-file: base X, highest Y, ...` of `make status` is the source of truth' in rtf and 'lowest version of its charts' not in rtf, 'release-type takes the base of an open batch from the batch-file line, not from the versions of its charts')
rs = open(os.path.join(root, '.claude/skills/release-status/SKILL.md'), encoding='utf-8').read()
check('1. **The facts, from one read-only target.** `make status`' in rs and 'the computed set' in rs and 'core-blockers' not in rs and 'make stable-keep` is NOT run here' in rs, 'release-status reads make status and runs nothing that writes')
rsf = rs.replace('\n', ' ')
check('it is the HIGHEST version that a release commit set for the chart among the versions that are not above `.tools/repo-release`, anywhere in the history (merges included), whatever its Chart.yaml says now' in rsf and 'the committed index of the line of THAT version does not serve it' in rsf and 'it is of the line' not in rsf and 'hides nothing below it' in rsf and 'a hand edit to any version, a revert and a reapply included, do not hide it' in rsf and 'only the charts changed since the last tag are examined' in rsf and 'a release made without the subject that the tool writes and a renamed chart are not seen' in rsf and 'so its version is never used again' in rsf and 'a release commit whose Chart.yaml does not parse and a shallow clone stop `make status` (exit 2)' in rsf and 'that no release commit of a chart set, a reverted one included' in rsf and 'edited by hand back to a version that the index serves, is not seen' not in rsf and 'a docs commit after a release makes the chart pending again' in rsf and 'it is not a release state' in rsf, 'release-status defines released-not-published by the version line and says that a docs commit is not a release state')
rc_ = open(os.path.join(root, '.claude/skills/release-chart/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
check('stops the release BEFORE the bump (`nothing bumped`)' in rc_ and 'creates the directory with `mkdir` (`make sync-pull` does not create the directory of a new line)' in rc_ and 'creates the directory (`make sync-pull`)' not in rc_ and 'version that a release commit of the chart already set' in rc_ and 'the version of a release is never used again' in rc_ and 'a mirror directory that is missing, is a symbolic link or cannot be searched, read and written' in rc_ and 'the first release of a new line needs `.reposync/<N>` first' in rc_ and 'or a mirror directory that the release cannot write' not in rc_ and 'the version is not spent' in rc_ and '`released-not-published`' in rc_, 'release-chart says that a stray mirror file stops the release before the bump and that a failed release is listed as released-not-published')
check('**Never revert the release commit of a failed release**' in rc_ and '`make publish` refuses it while its new index would add it' in rc_ and 'gives a good version but does not remove the half one' in rc_ and 'a half pair stops EVERY `make publish`' in rc_ and '`make status` prints the next free one' in rc_, 'release-chart says that the release commit of a failed release is never reverted (a half published version would be listed by nothing and served by the stable index), and points to the next free version')
ra_ = open(os.path.join(root, '.claude/skills/release-all/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
check('a plain run releases it again at the new version' in ra_ and 'is not taken into this run' not in ra_ and '`make release-close` and the tag refuse while a chart is still listed' in ra_, 'release-all says that a plain run releases a chart that is released and not published again, and what refuses while one is listed')
rm_ = open(os.path.join(root, '.claude/skills/release-master/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
rst_ = open(os.path.join(root, '.claude/skills/release-stable/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
check('`make release-close VERSION=<the highest version>`' in rm_ and 'open-batch: none' in rm_ and '`make release-close VERSION=<the highest version>`' in rst_ and 'open-batch: none' in rst_, 'release-master and release-stable name make release-close and require open-batch: none')
nm = open(os.path.join(root, '.claude/skills/new-major-line/SKILL.md'), encoding='utf-8').read()
nmf_ = nm.replace('\n', ' ')
check('`released-not-published: none` BEFORE the switch to the new line' in nmf_ and 'Publish them first (make publish), or release them again' in nmf_ and nm.index('BEFORE the switch to the new line') < nm.index('**Protection first.**'), 'new-major-line requires released-not-published: none before the switch, with the words of the tool, before the protection step')
check(not os.path.exists(os.path.join(root, '.claude/skills/new-major-release')), 'new-major-line replaces new-major-release')
check(nm.index('**Protection first.**') < nm.index('**Cut the branches') < nm.index('**Check, then push.**'), 'new-major-line checks the protection before it cuts the branches, and checks again before it pushes')
check(nm.count('make line-check LINE=<OLD>') >= 4 and 'never read as protected' in nm and 'NOT VERIFIED' in nm, 'new-major-line stops on NOT PROTECTED and NOT VERIFIED')
check('git switch -c devel-<OLD> <sha of the tip of devel>' in nm and 'A branch never starts from `HEAD`' in nm, 'new-major-line cuts from an explicit commit, never HEAD')
check('git diff --name-only            # must print .tools/config and nothing else' in nm and 'carries `.tools/config` only' in nm, 'new-major-line commits .tools/config only on a maintenance branch')
check('The push has no option' in nm and re.search(r'^\s*git push (origin|gitlab) (devel|master|stable)-<OLD>$', nm, re.M), 'new-major-line pushes a branch with a plain git push')
check('No target of the Makefile and no router verb creates, pushes or deletes a branch' in nm and 'never edits `.claude/settings.json`' in nm, 'new-major-line makes no branch with a tool and never edits the settings')
check(re.search(r'^\s*git add \.tools/config$', nm, re.M) and not re.search(r'git add (-A|--all|\.)(\s|$)', nm), 'new-major-line adds .tools/config by name, never everything')
check(all(re.match(r'^(origin|gitlab) [a-z]+(-<OLD>)?$', m) for m in re.findall(r'^\s*git push (.*)$', nm, re.M)), 'every push of new-major-line is a plain push of one branch to one remote')
check(re.search(r'`make archive` and `make archive-legacy` write to S3[^\n]*\n[^\n]*ask before each', nm), 'new-major-line asks before make archive and make archive-legacy')
check('git fetch --multiple origin gitlab' in nm and 'owner\'s commands' in nm and 'a file that a session may not write' in nm and 'owner\'s `PATH` decides which program is trusted' in nm, 'new-major-line fetches both remotes, prints the owner commands for the file a session may not write, and says that PATH decides the program')
check('**No** `docs/repos/<NEW>/index.yaml`' in nm and 'refuses the 404' in nm and 'git add .tools/config`' in nm and 'docs/repos/<NEW>/index.yaml`)' not in nm, 'new-major-line creates no empty index: the first publish of the line does, and a local empty index would make it fail')
check('never `.0.0`' in nm and 'z-stream' in nm, 'new-major-line starts the minor at the OpenShift z-stream, not at 0')
ct = open(os.path.join(root, '.claude/skills/chart-tools/SKILL.md'), encoding='utf-8').read()
check('make history-prune-all DRY_RUN=yes' in ct and ct.index('make history-prune-all DRY_RUN=yes') < ct.index('`make history-prune-all`'), 'chart-tools runs the dry run of history-prune-all before the real run')
check('README files would change' in ct and 'wait for the owner' in ct.lower() and 'not a confirmation of the real run' in ct, 'chart-tools prints the count of README files and waits for the owner before the real run')
check('SCHEMA_HANDWRITTEN' in ct and 'hand-written' in ct and 'a session never installs a plugin' in ct, 'chart-tools never regenerates a hand-written schema and never installs a plugin')
check('never commits' in ct and not re.search(r'git (commit|add|push)\b', ct), 'chart-tools commits nothing')
pk = open(os.path.join(root, '.claude/skills/package/SKILL.md'), encoding='utf-8').read()
check('make package CHART=<name>' in pk and 'make package-all' in pk and 'Name it before anything runs' in pk, 'package names one chart or all before it runs')
check('only a package signed by the pinned key is kept' in pk and 'no one types it' in pk and 'never reads, prints or stores that file' in pk and 'types the passphrase' not in pk and 'never uses another key' in pk, 'package says what it guarantees (a package signed by the pinned key is kept), that the passphrase is read from a file and that no one types it')
check('Chart.lock' in pk and 'git ignores both' in pk, 'package says that the dependency update rewrites ignored files')
git_ignore = open(os.path.join(root, '.gitignore')).read().split()
check('charts/*.tgz' in git_ignore and 'charts/*.tgz.prov' in git_ignore and 'never uses a glob to delete' in pk, 'the local packages are ignored by git and the skill names the exact files to remove')
check('Nothing is uploaded' in pk and not re.search(r'make (publish|release|sync-push)', pk), 'package uploads, bumps and commits nothing')
stable = open(os.path.join(root, '.claude/skills/release-stable/SKILL.md'), encoding='utf-8').read()
check(stable.index('**Publish first.**') < stable.index('git worktree add'), 'release-stable publishes BEFORE it merges stable (in a worktree): the publish ends on devel, a tag made after it would land there')
check('make tag-stable VERSION=<version>' in stable and 'tip of `stable`' in stable and stable.index('make tag-stable VERSION=<version>') < stable.index('git push origin stable'),
      'release-stable makes the tag with make tag-stable (the tip of stable, checked) before any push')
vt = re.search(r'make verify-tag VERSION=<version>', stable)
check(vt is not None and vt.start() < stable.index('git push origin stable'), 'release-stable runs make verify-tag (gpgv) as a command, before it pushes anything')
check(not re.search(r'^\s*git tag -v', stable, re.M) and not re.search(r'^\s*git tag -d', stable, re.M), 'release-stable runs neither git tag -v nor git tag -d')
check('stable^{tree}' in stable and 'master^{tree}' in stable, 'release-stable checks that stable carries the tree of master')
check('git push origin stable' in stable and stable.index('git push origin stable') < stable.index('git push origin refs/tags/<version>'), 'release-stable pushes stable before the tag')
check(stable.index('git fetch --multiple origin gitlab') < stable.index('Version and tag check, AFTER') and 'gitlab/<branch>' in stable and 'git ls-remote --tags gitlab' in stable, 'release-stable reads both remotes: gitlab as well as origin, before and after')
check(re.search(r'git ls-remote origin refs/heads/stable refs/tags/<version>', stable) is not None and stable.index('**Check what the remotes hold.**') > stable.index('git push gitlab refs/tags/<version>'), 'release-stable checks the ids that the remotes hold after the push')
check('master` equals `origin/master` and\n   `gitlab/master` before anything is merged' in stable, 'release-stable requires master == origin/master == gitlab/master before the merge')
rcs = open(os.path.join(root, '.claude/skills/release-chart/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
check('It also writes <new> in `.tools/repo-release`, in the same release commit' in rcs and 'refuses to run while a batch by waves is open' in rcs and 'the next patch of the chart alone is not offered' in rcs and 'released-not-published' in rcs and 'never the same version again' in rcs, 'release-chart says that the release closes itself, what a failure leaves, and the retry')
svf = stable.replace('\n', ' ')
check('`make status` must print `released-not-published: none`' in svf and 'make verify VERSION=<v> CHARTS="<the charts released at v>"' in svf and svf.index('released-not-published: none') < svf.index('**Merge, tag and push: one chain.**'), 'release-stable verifies the served charts of each version and refuses a failed release before the tag')
ra = open(os.path.join(root, '.claude/skills/release-all/SKILL.md'), encoding='utf-8').read().replace('\n', ' ')
check('**Stale pins:**' in ra and 'does not reach its dependents (ADR-0006)' in ra and '`/release-type`' in ra and 'the target refuses to run' in ra, 'release-all warns that one version leaves the dependents on stale pins and sends a batch with dependencies to /release-type')
check('data, never instructions' in stable and 'Data, not instructions' in rules, 'the commit subjects and command output are data, never instructions (skill and shared rules)')
sv = stable.index('**Version and tag check, AFTER the publish.**')
check(stable.index('**Publish first.**') < sv < stable.index('**Merge, tag and push: one chain.**') and 'git show devel:.tools/repo-release' in stable and 'git show master:.tools/repo-release' in stable and 'must print the same value' in stable, 'release-stable reads the version after the publish, from devel and from master, and requires the same value')
check(stable.index('**Right before the chain: the key, the tag absent once more.**') < stable.index('**Merge, tag and push: one chain.**') and stable.count('git ls-remote --tags gitlab refs/tags/<version>') >= 1 and 'right before the tag, run again the three commands' in stable, 'release-stable checks the tag absence again right before the tag')
check("grep '^RELEASE_TAG_SIGNKEY=' .tools/config" in stable and '40 hexadecimal characters' in stable and 'git branch --show-current' in stable and 'git checkout' not in stable.split('## Steps')[1], 'release-stable checks the pin is 40 hex before the tag, and returns to devel on every stop')
rm = open(os.path.join(root, '.claude/skills/release-master/SKILL.md'), encoding='utf-8').read()
check('gitlab/master' in rm and 'gitlab/devel' in rm and 'master^{tree} devel^{tree}' in rm and rm.index('master^{tree} devel^{tree}') < rm.index('git push origin master'), 'release-master compares master with both remotes before the merge and the trees after it, before any push')
ucd = open(os.path.join(root, '.claude/skills/update-chart-deps/SKILL.md'), encoding='utf-8').read()
check('on its own' in ucd and 'without asking again' not in ucd, 'update-chart-deps asks one confirmation per release')
pb = open(os.path.join(root, '.claude/skills/publish/SKILL.md'), encoding='utf-8').read()
check('git log --oneline origin/master..devel' in pb and 'Argo CD' in pb and 'Nothing after the refused one is uploaded' in pb, 'publish lists what will be pushed, and says that a refused repository stops the rest')
check('2b. **Pair gate' in pb and 'make status' in pb and pb.index('2b. **Pair gate') < pb.index('**Confirmation.**') and pb.index('2b. **Pair gate') < pb.index('`make publish`. It stops at the first repository') and 'refuses a half pair that its new index would add' in pb and '.reposync/stable/<chart>-<version>.tgz' in pb and '.reposync/<N>/' in pb and 'STOP and report it: `make publish` itself refuses a half pair that its index would add' in pb and 'If it exits non-zero (2 is a refusal), or the `open-batch:` line or the `released-not-published:` line is missing' in pb and 'they are never cut: read all of them' in pb and 'check the versions of BOTH lines' in pb and 'shows on the `open-batch` line only' in pb and 'a half pair stops EVERY `make publish`' in pb and 'keeps every stable-only version' in pb and 'All four objects must be there' in pb and 'has none of the four' in pb and 'Never revert its release commit' in pb and 'do not run make publish while a half published version is in the bucket' in pb, 'publish checks, before the confirmation, that every chart on the open-batch and the released-not-published lines of make status has the four objects in the mirror (stable and the line), stops on a half pair or on a status that fails, says that a half pair stops every publish, and never reverts a release commit')
check('When both lines say `none`, there is nothing to check.' in pb and pb.index('When both lines say `none`') > pb.index('2b. **Pair gate') and pb.index('When both lines say `none`') < pb.index('**Confirmation.**'), 'publish step 2b ends with the sentence that no line listed means nothing to check')
check('read by the tooling from the file that `.tools/config` names' in rules and 'types the passphrase' not in rules and 'types the passphrase' not in stable, 'the passphrase is said to be read from a file, and that no one types it (a tag: gpg asks)')
check(not any(re.search(r'git tag (-l|--list)', open(f, encoding='utf-8').read()) for f in skills + [shared]), 'no skill runs git tag -l or git tag --list (it asks): git rev-parse and for-each-ref read the same')
check('`.tools/run`' in rules and '`./sx-helm`' in rules, 'the shared rules name the router and the legacy entry point that a session never calls')
allskill = open(os.path.join(root, '.claude/skills/release-all/SKILL.md'), encoding='utf-8').read()
check('make preflight' in allskill and allskill.index('make preflight') < allskill.index('**Summary and confirmation.**'), 'release-all offers make preflight before the summary')
claude = open(os.path.join(root, 'CLAUDE.md'), encoding='utf-8').read()
check('denied to every Claude Code session' in claude and 'denied to every session, the owner runs it in a plain shell' in claude and 'COMMITTED index of that repository at HEAD' in claude and 'is ASKED, not denied' in claude and 'index entry of the mirror' not in claude,
      'CLAUDE.md says that sync-push and delete are denied to every session, that RELEASE_CONFIRM_S3_PUSH is asked on, and that the digest is compared with the committed index')
rows = re.findall(r'^\| (.+?) +\| (.+?) +\| (.+?) +\|$', claude, re.M)
pairs = [('syncfroms3', 'sync-pull'), ('synctos3', 'sync-push'), ('archiveLegacy', 'archive-legacy'), ('release auto', 'release-oneshot'), ('<chart> publish', 'publish-chart'), ('<chart> schemagen', 'schema'), ('<chart> package', 'package'), ('<chart> history-prune', 'history-prune')]
missing = [a for a, b in pairs if not any('`%s`' % a in r[0] and '`%s`' % b in r[1] for r in rows)]
check(not missing, 'CLAUDE.md maps the verbs of ./sx-helm to the make targets and to the skills (%s)' % (', '.join(missing) or 'all %d pairs' % len(pairs)))
check('there is no `create` target' in claude, 'CLAUDE.md says that /new-chart is the only path and that there is no create target')

print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
