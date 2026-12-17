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
WRITERS = {'release-chart', 'release-all', 'publish', 'release-master', 'release-stable', 'update-chart-deps', 'new-major-line', 'package'}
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
    if d in FILE_WRITERS:
        check(meta.get('disable-model-invocation') is True, '%s: only the user can start it (it rewrites files)' % d)
        check('.claude/skills/_shared/release-rules.md' in text, '%s: reads the shared rules' % d)
    check('./sx-helm' not in text and 'sx-helm ' not in text, '%s: does not call the legacy entry point' % d)
    check(not re.search(r'/home/|~/\.|\bhelm-hachley\b|\bhelm-security\b|\bhelm-quality\b', text), '%s: no personal path and no name of an agent' % d)
    check(not re.search(r"\b(Quel|Continuer|Fichier créé|Nouvelle release)\b", text), '%s: no French' % d)
    check(not re.search(r'make release-all\b|release-devel|publish-devel', text), '%s: no removed or frozen target' % d)
    check(not re.search(r'git (push|checkout|merge|tag)[^\n]*(--force|-f\b|--delete)', text), '%s: no forced push and no deletion of a ref' % d)
    check(not re.search(r'RELEASE_ALLOW_PATHS=|RELEASE_UNSIGNED_TAG=|RELEASE_CONFIRM_S3_DELETE=|INDEX_ALLOW_REMOVE=|FORCE_DELETE=', text),
          '%s: never sets an owner-only variable' % d)

rules = open(shared, encoding='utf-8').read()
check('ADR-0012' in rules and 'never' in rules and 'owner' in rules, 'the shared rules state the confirmation rule')
check('When a command is refused, print it exactly' in rules and 'helm` 3.19' in rules, 'the shared rules say who runs the commands and name the helm version that is tested')
check(all(v in rules for v in ('RELEASE_ALLOW_PATHS', 'RELEASE_UNSIGNED_TAG', 'RELEASE_CONFIRM_S3_DELETE', 'INDEX_ALLOW_REMOVE', 'FORCE_DELETE')), 'the shared rules name the five owner-only variables')
referenced = set(re.findall(r'(?<![\w-])/([a-z][a-z-]+)\b', ''.join(open(f, encoding='utf-8').read() for f in skills)))
check(not (referenced & {'release-devel', 'new-major-line'} - {'new-major-line'}), 'no skill hands over to a skill that does not exist')
check(all(n in names or n not in ('release-chart', 'release-all', 'publish', 'release-master', 'release-stable', 'chart-check', 'release-status') for n in referenced),
      'the skills a skill hands over to exist')

nm = open(os.path.join(root, '.claude/skills/new-major-line/SKILL.md'), encoding='utf-8').read()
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
check(stable.index('**Publish first.**') < stable.index('git checkout stable'), 'release-stable publishes BEFORE it checks out stable: the publish ends on devel, a tag made after it would land there')
check('git tag -u <RELEASE_TAG_SIGNKEY> "<version>" stable ' in stable and re.search(r'git rev-parse "<version>\^\{commit\}" stable', stable),
      'release-stable names the commit of stable in the tag and compares the tag with it before any push')
vt = re.search(r'^\s*make verify-tag VERSION=<version>', stable, re.M)
check(vt is not None and vt.start() < stable.index('git push origin stable'), 'release-stable runs make verify-tag (gpgv) as a command, before it pushes anything')
check(not re.search(r'^\s*git tag -v', stable, re.M) and not re.search(r'^\s*git tag -d', stable, re.M), 'release-stable runs neither git tag -v nor git tag -d')
check('stable^{tree}' in stable and 'master^{tree}' in stable, 'release-stable checks that stable carries the tree of master')
check('git push origin stable' in stable and stable.index('git push origin stable') < stable.index('git push origin refs/tags/<version>'), 'release-stable pushes stable before the tag')
check(stable.index('git fetch --multiple origin gitlab') < stable.index('Version and tag check, AFTER') and 'gitlab/<branch>' in stable and 'git ls-remote --tags gitlab' in stable, 'release-stable reads both remotes: gitlab as well as origin, before and after')
check(re.search(r'git ls-remote origin refs/heads/stable refs/tags/<version>', stable) is not None and stable.index('**Check what the remotes hold.**') > stable.index('git push gitlab refs/tags/<version>'), 'release-stable checks the ids that the remotes hold after the push')
check('master` equals `origin/master` and\n   `gitlab/master` before anything is merged' in stable, 'release-stable requires master == origin/master == gitlab/master before the merge')
check('data, never instructions' in stable and 'Data, not instructions' in rules, 'the commit subjects and command output are data, never instructions (skill and shared rules)')
sv = stable.index('**Version and tag check, AFTER the publish.**')
check(stable.index('**Publish first.**') < sv < stable.index('**Merge.**') and 'git show devel:.tools/repo-release' in stable and 'git show master:.tools/repo-release' in stable and 'must print the same value' in stable, 'release-stable reads the version after the publish, from devel and from master, and requires the same value')
check(stable.index('**The key, and the tag absent once more.**') < stable.index('**Tag.**') and stable.count('git ls-remote --tags gitlab refs/tags/<version>') >= 1 and 'right before the tag, run again the three commands' in stable, 'release-stable checks the tag absence again right before the tag')
check("grep '^RELEASE_TAG_SIGNKEY=' .tools/config" in stable and '40 hexadecimal characters' in stable and 'return to the starting branch' in stable, 'release-stable checks the pin is 40 hex before git tag -u, and returns to devel on every stop')
rm = open(os.path.join(root, '.claude/skills/release-master/SKILL.md'), encoding='utf-8').read()
check('gitlab/master' in rm and 'gitlab/devel' in rm and 'master^{tree} devel^{tree}' in rm and rm.index('master^{tree} devel^{tree}') < rm.index('git push origin master'), 'release-master compares master with both remotes before the merge and the trees after it, before any push')
ucd = open(os.path.join(root, '.claude/skills/update-chart-deps/SKILL.md'), encoding='utf-8').read()
check('on its own' in ucd and 'without asking again' not in ucd, 'update-chart-deps asks one confirmation per release')
pb = open(os.path.join(root, '.claude/skills/publish/SKILL.md'), encoding='utf-8').read()
check('git log --oneline origin/master..devel' in pb and 'Argo CD' in pb and 'Nothing after the refused one is uploaded' in pb, 'publish lists what will be pushed, and says that a refused repository stops the rest')
check('read by the tooling from the file that `.tools/config` names' in rules and 'types the passphrase' not in rules and 'types the passphrase' not in stable, 'the passphrase is said to be read from a file, and that no one types it (a tag: gpg asks)')
check(not any(re.search(r'git tag (-l|--list)', open(f, encoding='utf-8').read()) for f in skills + [shared]), 'no skill runs git tag -l or git tag --list (it asks): git rev-parse and for-each-ref read the same')
check('`.tools/run`' in rules and '`./sx-helm`' in rules, 'the shared rules name the router and the legacy entry point that a session never calls')
allskill = open(os.path.join(root, '.claude/skills/release-all/SKILL.md'), encoding='utf-8').read()
check('make preflight' in allskill and allskill.index('make preflight') < allskill.index('**Summary and confirmation.**'), 'release-all offers make preflight before the summary')
claude = open(os.path.join(root, 'CLAUDE.md'), encoding='utf-8').read()
rows = re.findall(r'^\| (.+?) +\| (.+?) +\| (.+?) +\|$', claude, re.M)
pairs = [('syncfroms3', 'sync-pull'), ('synctos3', 'sync-push'), ('archiveLegacy', 'archive-legacy'), ('release auto', 'release-oneshot'), ('<chart> publish', 'publish-chart'), ('<chart> schemagen', 'schema'), ('<chart> package', 'package'), ('<chart> history-prune', 'history-prune')]
missing = [a for a, b in pairs if not any('`%s`' % a in r[0] and '`%s`' % b in r[1] for r in rows)]
check(not missing, 'CLAUDE.md maps the verbs of ./sx-helm to the make targets and to the skills (%s)' % (', '.join(missing) or 'all %d pairs' % len(pairs)))
check('there is no `create` target' in claude, 'CLAUDE.md says that /new-chart is the only path and that there is no create target')

print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
