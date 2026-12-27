#!/usr/bin/env bash
# Test (python3, no network, no cluster) of the permission rules of automated sessions, .claude/settings.json (ADR-0012), in the model the owner
# chose on 2026-12-13 ("empty allow"), amended on 2026-12-19 (P1e: fewer asks, still no allow rule):
#   - allow is EMPTY: an allow rule with free arguments runs code through shell features (process substitution, redirections with globs,
#     quotes inside option names, a crafted .git in another directory), so every command that is neither asked nor denied is decided by the
#     auto mode;
#   - publication (the release tooling typed directly, signing and tags, every git push, aws, helm push), Secret reads, cluster writes and
#     cluster contacts (kubectl, oc, helm install/upgrade/uninstall/--dry-run=server/--validate), helm plugin/--post-renderer, the git forms that
#     run code or hide an edit (-C, -c, config, update-ref, update-index, --exec*, --output...), command substitution ($( ) and backticks) and
#     any redirection to a file (2>&1 stays free) ask;
#   - P1e (owner decision of 2026-12-19): git commit, merge, am, reset, apply, diff --no-index and helm --output-dir, --set-file and remote
#     charts are no longer asked: the auto mode decides them (a sandboxed session cannot write .git; FREED pins them);
#   - the S3 deletion, overwrite and bucket or iam changes, the mirror upload, make delete, and the git push forms that overwrite or delete remote
#     refs or carry quotes or backslashes are denied; deny wins;
#   - every asked and denied rule also applies behind a wrapper (VAR=x, env, nice, timeout);
#   - Edit and Write are denied on the trusted tooling (project-relative paths);
#   - no defaultMode, no hooks or apiKeyHelper, no additionalDirectories, no home path in the file, and the local permission file is not tracked
#     and is ignored.
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
command -v python3 >/dev/null 2>&1 || { echo "FAIL python3 is not installed"; exit 1; }
TRACKED=$(git -C "$ROOT" ls-files .claude 2>/dev/null; echo "git-exit:$?")
IGNORED=$(git -C "$ROOT" check-ignore .claude/settings.local.json 2>&1; echo "exit:$?")
exec python3 -I - "$ROOT" "$TRACKED" "$IGNORED" <<'PY'
import json, os, re, sys
root, tracked, ignored = sys.argv[1:4]
PASS = FAIL = 0


def check(ok, msg):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + msg)
    else:
        FAIL += 1
        print('FAIL ' + msg)


raw = open(os.path.join(root, '.claude/settings.json')).read()
settings = json.loads(raw)
perm = settings['permissions']


def rules(kind):
    out = []
    for r in perm.get(kind, []):
        m = re.fullmatch(r'Bash\((.*)\)', r, re.S)
        if m:
            pat = '.*'.join(re.escape(p) for p in re.split(r'\*+', m.group(1)))
            if pat.endswith(r'\ .*') and m.group(1).count('*') == 1:  # a trailing " *" as the only wildcard also matches the bare command
                pat = pat[:-len(r'\ .*')] + r'(\ .*)?'
            out.append((r, re.compile(pat, re.S)))
    return out


R = {k: rules(k) for k in ('deny', 'ask', 'allow')}


def simple(cmd):
    for kind in ('deny', 'ask', 'allow'):
        if any(rx.fullmatch(cmd) for _, rx in R[kind]):
            return kind
    return 'prompt'


def split(cmd):
    # split on && || ; | & outside quotes (not the & of 2>&1 or &>), as Claude Code checks each command of a compound one
    parts, cur, q, i = [], '', None, 0
    while i < len(cmd):
        ch = cmd[i]
        if q:
            cur += ch
            if ch == q:
                q = None
        elif ch in '"\'':
            q = ch
            cur += ch
        elif cmd.startswith('&&', i) or cmd.startswith('||', i):
            parts.append(cur)
            cur = ''
            i += 1
        elif ch in ';|\n' and not (ch == '|' and i and cmd[i - 1] == '>'):  # ">|" is a redirection (noclobber), not a pipe
            parts.append(cur)
            cur = ''
        elif ch == '&' and not (i and cmd[i - 1] in '<>') and not cmd.startswith('&>', i):
            parts.append(cur)
            cur = ''
        else:
            cur += ch
        i += 1
    parts.append(cur)
    parts = [p.strip() for p in parts if p.strip()] or [cmd]
    # a subshell ( ... ) or a group { ...; } is checked like the commands inside it
    out = []
    for p in parts:
        out.append(p)
        q = re.sub(r'^[({]\s*|\s*[)}]$', '', p).strip()
        if q and q != p:
            out.append(q)
    return out


def effective(cmd):
    kinds = [simple(p) for p in split(cmd)]
    for kind in ('deny', 'ask', 'prompt'):
        if kind in kinds:
            return kind
    return 'allow'


DENY = ['make sync-push', 'make delete CHART=x', 'make -C /tmp/x sync-push', './sx-helm synctos3', 'sx-helm x delete', 'aws s3 rm s3://b/x --recursive',
        'aws s3 sync . s3://b --delete', 'aws s3api delete-object --bucket b --key k', 'aws --profile p s3 rm s3://b/x', 'aws s3 rb --force s3://b',
        'aws s3 mv s3://b/a s3://b/b', 'aws s3api put-bucket-policy --bucket b --policy file://p', 'aws s3api put-object --bucket b --key k --body f',
        'aws s3 cp f s3://b/stable/x.tgz', 'aws --profile p s3 cp f s3://b/x', 'aws iam create-access-key', 'git push --force origin devel',
        'git push -f origin devel', 'git push origin devel --force-with-lease', 'git push --delete origin x', 'git push -d origin x', 'git push origin :x',
        'git push origin +devel', 'git push --mirror gitlab', 'git push --prune origin', 'git -C /tmp/x push --force origin devel',
        "git push origin '+devel'", 'git push origin "--force" devel', 'git push origin x\\ y',
        'X=1 make sync-push', 'env make delete CHART=x', 'timeout 5 aws s3 rb s3://b', 'nice git push --force origin devel', 'AWS_PROFILE=p aws s3api delete-object --bucket b --key k',
        'cd /tmp/x && make sync-push', 'true; git push origin :x', 'git push origin devel | git push --delete origin x',
        'git push --mirr gitlab', 'git push --prun origin', 'git push --delet origin x', 'aws s3 sync . s3://b/stable', 'aws s3api copy-object --bucket b --key k --copy-source b/x',
        'git log\ngit push --force origin devel', '/abs/path/sx-helm synctos3', '/abs/sx-helm chart-x delete', 'git push --de origin x', 'git push --mi gitlab',
        'git send-pack git@github.com:x/y devel', 'git http-push https://x devel', 'gh api -X DELETE repos/x/y/git/refs/tags/1', 'gh api repos/x/y/rulesets',
        'gh repo delete x/y --yes', 'gh release delete v1', 'aws codecommit delete-repository --repository-name x', 'aws configure set x y',
        'aws sts assume-role --role-arn a --role-session-name s', 'aws s3api create-multipart-upload --bucket b --key k', 'aws s3api upload-part --bucket b',
        'aws s3control put-public-access-block', 'aws s3 website s3://b',
        # P1: the sync-push and delete verbs right after the router (plain or quoted, any prefix), or after make by path or gmake
        '.tools/run sync-push', './.tools/run delete', 'CHART=x .tools/run delete', '/bin/bash -p .tools/run sync-push', 'bash .tools/run "delete"',
        "env .tools/run 'sync-push'", '/abs/path/.tools/run delete', 'nice timeout 9 /abs/.tools/run sync-push', 'bash .tools//run delete',
        'bash -p .tools/./run sync-push', 'FORCE_DELETE=yes RELEASE_CONFIRM_S3_DELETE=yes CHART=x bash -p .tools/run delete', './run sync-push',
        './run delete', './/run delete', 'bash run delete', 'bash -p run sync-push', 'sh run delete', '/usr/bin/make sync-push',
        '/usr/bin/make -C /tmp/x delete CHART=x', 'gmake sync-push', 'gmake delete CHART=x', 'make release-oneshot; .tools/run delete',
        'make -k delete CHART=x',
        '.tools/run "sync-push"', ".tools/run 'delete'", "/abs/.tools/run 'sync-push'", '/abs/.tools/run "delete"', 'sh run sync-push', 'bash -p run delete']
# TAG1 v3: the spellings of tag-stable and of the /release-stable chain (one line, no backslash) are asked, never denied
TAG_STABLE_ASK = ['make tag-stable VERSION=1.2.3', 'VERSION=1.2.3 make tag-stable', '/usr/bin/make tag-stable VERSION=1.2.3',
    'gmake tag-stable VERSION=1.2.3', 'make -s tag-stable VERSION=1.2.3', 'make -f Makefile tag-stable VERSION=1.2.3',
    r'''WT=$(mktemp -d "${TMPDIR:-/tmp}/release-stable-1.2.3.XXXXXX") && echo "worktree: $WT" && git worktree add "$WT" stable && git -C "$WT" merge master --no-edit -m "chore: merge master into stable for release 1.2.3" && [ "$(git rev-parse 'refs/heads/stable^{tree}')" = "$(git rev-parse 'refs/heads/master^{tree}')" ] && make tag-stable VERSION=1.2.3 && make verify-tag VERSION=1.2.3 && git push origin stable && git push gitlab stable && git push origin refs/tags/1.2.3 && git push gitlab refs/tags/1.2.3''']
ASK = TAG_STABLE_ASK + ['make release CHART=x', 'make release-charts', 'make release-all', 'make publish', 'make package CHART=x', 'make archive', 'INTERACTIVE=false VERSION=1.2.3 make release CHART=x',
       './sx-helm cluster-x release', './sx-helm publish', './sx-helm x package', './sx-helm archive',
       'git -C /tmp/x merge devel', 'gpg --sign x', 'GNUPGHOME=/tmp/g gpg --sign x', 'git tag -s v -m x', 'git -C . tag', 'helm package charts/x --sign --key k',
       'git push -q origin refs/tags/21.3.477', 'git push --tags origin', 'git push origin HEAD:refs/tags/x',
       'aws s3 ls', 'env aws s3 ls', 'oc get secret x -o yaml', 'oc get -n x secrets', 'oc get -n x SECRETS', 'oc get Secret x', 'oc get --raw /api', 'oc get pods --server https://x',
       'oc get pods --token t', 'oc extract secret/x', 'oc create secret generic d --from-file=a=b', 'oc apply -f x.yaml', 'oc delete pod x', 'oc patch node x', 'oc annotate secret x a=b',
       'oc label secret x a-', 'oc set data secret/x --from-file=a=b', 'oc adm policy add-cluster-role-to-user cluster-admin u', 'oc exec pod -- sh', 'oc rsh pod',
       'oc debug node/x', 'oc cp f pod:/x', 'oc scale deploy x --replicas=0', 'oc rollout restart deploy/x', 'kubectl get pods', 'helm install x c', 'helm upgrade x c',
       'helm uninstall x', 'helm template x c --dry-run=server', 'helm template x c --validate',
       'helm push x.tgz oci://example.com', 'helm plugin install https://example.com/p', 'helm template x c --post-renderer ./evil',
       'git -C . status', 'git -C /tmp/x log', 'git config core.fsmonitor x push', 'git update-ref refs/heads/stable HEAD',
       'git -c core.pager=x log', 'git diff --output=/tmp/x', 'git log --config-env=a=b', 'git --exec-path=/tmp/x status',
       'git fetch --upload-pack=/tmp/x origin', 'git ls-remote -u /tmp/x origin', 'git push --receive-pack=/tmp/x origin devel',
       'GIT_CONFIG_COUNT=1 git status', 'GIT_EXTERNAL_DIFF=x git diff', 'MAKEFLAGS=--eval=x make sync-pull',
       'git log $(id)', 'git log `id`', 'git log -1 --format=x > ~/.config/git/config', 'git rev-parse --git-dir > .claude/settings.json', 'git log > .cla*/x',
       'git log >> x', 'git log >x', 'git status 2>/dev/null', 'git log | tee .tools/x', 'git show HEAD:x | tee -a ~/.ssh/authorized_keys', 'git log > "x"',
       '/usr/local/bin/aws s3 rm s3://b/x', 'python3 -m awscli s3 mv s3://b/a s3://b/b', 'bash -c "aws s3api put-object --bucket b"', 'routerSyncToS3', 'x routerChartDelete y',
       'xargs git push --force', 'env -i make sync-push',
       # P1: every make target that signs, uploads, commits, merges, tags or pushes, old and new names, by path or gmake
       'make release-oneshot', 'make release-close', 'make release-close VERSION=21.3.9', 'make release-charts GROUP=core', '.tools/run release-close',
       'make publish-chart CHART=x', 'make publish-devel', 'make package-all', 'make archive-legacy', '/usr/bin/make release CHART=x',
       '/usr/bin/make publish', '/usr/bin/make package-all', '/usr/bin/make archive', 'gmake release CHART=x', 'gmake publish', 'gmake archive',
       '/usr/local/bin/gmake package-all',
       # P1: any direct call of the router asks, whatever the verb or its spelling, and the sync-push and delete verbs in other spellings
       '.tools/run release', './.tools/run publish', 'bash -p .tools/run release-oneshot', '/bin/bash -p .tools/run publish-chart', '/abs/path/.tools/run package',
       'env CHART=x VERSION=1.2.3 .tools/run release', 'nice timeout 60 .tools/run archive', '.tools/run "pub""lish"', ".tools/run pub''lish",
       '.tools/run${IFS}publish', '.tools/run lint', '.tools/run help', '.tools/run list', 'VERSION=21.3.502 .tools/run verify', '.tools/run stable-keep',
       'bash .tools/run', 'bash .tools//run publish', '.tools/./run release', './run publish', './run lint', 'bash run release', 'bash -p run publish',
       './run\tdelete', 'bash run\tpublish', '.tools/run\tdelete', '.tools/run  delete', '.tools/run ""delete', '.tools/run del"ete"', ".tools/run d'e'lete",
       # P1: the tooling library sourced into a shell, a shell -c naming make or the tooling, and the router functions
       'source .tools/cli', '. .tools/cli', 'source .tools/config', '. .tools/config', 'env x=1 source .tools/config', '. ./.tools/cli', 'source cli-s3', '. ./cli', 'bash -c ". .tools/cli; doX"', 'bash -c "make delete CHART=x"',
       "sh -c 'make sync-push'", 'bash -c "cd .tools && ./run delete"', 'routerChartRelease x', 'routerReleaseChartsOnly', 'routerArchiveLegacy',
       'routerChartPackage x', 'routerPackageAll', 'routerPublishDevel', 'routerChartPublish x',
       # P1: make options that load other makefiles or directories or change how variables are taken, also bundled
       'make -f /tmp/x.mk lint', 'make -rf /tmp/x.mk lint CHART=x', 'make -kf /tmp/x.mk lint', 'make -f/tmp/x.mk lint', 'make -C /tmp/x lint', 'make -kC /tmp/x lint',
       'make -C/tmp/x lint', 'make -fx.mk lint', 'make -rf/tmp/x.mk lint', 'make -Cx lint', 'make -kC/tmp/x lint', 'make -Ex lint', 'make -E x lint', 'make -rE x lint', 'make -e list', 'make -se lint CHART=x', 'make -ke list', 'make -eB list', 'make --makefile=/tmp/x.mk lint', 'make --eval=x lint', 'make --ev=x lint', 'make --directory=/tmp/x lint',
       'make --dir=/tmp/x lint', 'make --file=/tmp/x.mk lint', 'make --makefile /tmp/x.mk lint', 'make --environment-overrides list',
       'MAKEFILES=/tmp/x.mk make lint CHART=x', 'env MAKEFILES=/tmp/x.mk make list', 'GNUMAKEFLAGS=-j2 make lint CHART=x', 'env .SHELLFLAGS=-cx make list',
       # P1: a make command that holds a dollar, a quote, a backslash or a tab, or redefines a variable of the Makefile
       "make list 'X=${shell id}'", 'make list X=${shell id}', 'make${IFS}delete CHART=x', 'make${IFS}release CHART=x', 'make list FORCE=$HOME',
       'make de"lete" CHART=x', "make rel'ease' CHART=x", 'make pub\\lish', 'make lint CHART=x \\RUN=sh', "make lint CHART=x 'RUN'=sh",
       'make lint CHART=x "RUN"=sh', "make conventions CHARTS='a b'", 'make\tdelete CHART=x', 'make lint\tRUN=/tmp/x', '/usr/bin/make list "SHELL=/x"',
       'make lint RUN=/tmp/x', 'make lint SX=/tmp/x', '/usr/bin/make list X=$Y', "/usr/bin/make list 'X=y'", '/usr/bin/make pub\\lish', 'make list SHELL=/tmp/x', 'make list .SHELLFLAGS=-cx', 'make list need=x', 'make list X!=id', 'make lint CHART=x Y!=touch',
       # P1: the Makefile's own allow-list, makefile list and goals, and a subshell or group holding make or the tooling
       'make lint CHART=x MAKEFILE_LIST=/tmp/x', 'make lint CHART=x PARAMETERS=RUN', 'make list .DEFAULT_GOAL=x', '.EXTRA_PREREQS=/tmp/x make list',
       '(make lint CHART=x)', '(cat .tools/x)', '{ make lint CHART=x; }', '{ cat .tools/x; }',
       # P1: the owner-only variables, by name: set, appended, declared or printed into
       'INDEX_ALLOW_REMOVE=x-1.0.0 make list', 'make publish INDEX_ALLOW_REMOVE=x-1.0.0', 'RELEASE_ALLOW_PATHS=a make list', 'export RELEASE_UNSIGNED_TAG=yes',
       'env RELEASE_CONFIRM_S3_DELETE=yes make list', 'FORCE_DELETE=yes make list', 'RELEASE_CONFIRM_S3_DELETE+=yes make list', 'declare -x FORCE_DELETE=yes', 'export RELEASE_CONFIRM_S3_PUSH=yes', 'RELEASE_CONFIRM_S3_PUSH=yes make list',
       'env RELEASE_CONFIRM_S3_PUSH=yes make publish', 'RELEASE_CONFIRM_S3_PUSH+=yes make list', 'printf -v RELEASE_CONFIRM_S3_PUSH yes',
       'printf -v INDEX_ALLOW_REMOVE x']
ALLOW = []
FORMER_ALLOW = ['git status', 'git status --short', 'git log --oneline -3', 'git log 2>&1', 'git diff --stat', 'git show HEAD', 'git rev-parse --short HEAD', 'git cat-file -t x',
         'git verify-tag --raw 21.3.476', 'git patch-id --stable', 'git for-each-ref refs/tags', 'git describe --tags', 'git branch --show-current', 'git fetch -q origin',
         'git fetch origin', 'git fetch -q origin --tags', 'git ls-remote origin refs/heads/devel', 'git ls-remote gitlab refs/tags/21.3.476', 'git checkout devel',
         'git checkout -q stable', 'git push origin devel', 'git push -q origin devel master stable', 'git push gitlab stable', 'git push -q gitlab devel master',
         'helm template x charts/x -f v.yaml', 'helm lint charts/x', 'helm show values charts/x', 'helm verify x.tgz', 'oc get pods -n x', 'sha256sum x.patch', 'sleep 5', 'cat']
# P1: the read-only make targets stay free (no rule: the auto mode decides), also with the usual make options
FREE = ['make', 'make help', 'make list', 'make version', 'make changed-charts', 'make info CHART=x', 'make test CHART=x', 'make lint CHART=x', 'make lint-all',
        'make test-all', 'make schema CHART=x', 'make static', 'make conventions', 'make conventions CHARTS=a', 'make schema-check',
        'make render-compare REF=21.3.501', 'make preflight', 'make postflight', 'make verify VERSION=21.3.502', 'make verify VERSION=21.3.502 CHARTS=a',
        'make history-prune CHART=x DRY_RUN=yes', 'make history-prune-all DRY_RUN=yes', 'make stable-keep', 'make sync-pull', 'INTERACTIVE=false make test-all',
        'make -j4 lint CHART=x', 'make -s info CHART=x', 'make -n preflight', 'make -s verify VERSION=21.3.502', 'make lint CHART=x | tail -5', 'make test-all 2>&1',
        'make status', 'make status GROUP=core', 'make line-check LINE=21', 'make line-check LINE=22']
# P1: reading and searching stay free (no rule), even when the text names make, the router or a dangerous verb
FREE_READS = ["grep -rn 'make delete' CLAUDE.md", 'grep -rn "make lint" docs/', 'git log --grep=make --grep=delete', "git log -S'make delete'",
              'python3 .tools/history-prune.py --dry-run', 'python3 .tools/stable-keep.py --check', 'git diff -- .tools/history-prune.py',
              'bash tests/release/run-log.sh', 'gh run list', 'gh run view 1', 'pre-commit run --all-files', 'ls -la .tools/']
# P1: reading the router asks (it names .tools/run) and is never denied
READ_ROUTER = ['grep -n delete .tools/run', 'git diff HEAD -- .tools/run', 'sed -n 1,20p .tools/run', 'grep -n sync-push .tools/run Makefile',
               'grep -n x .tools/run -e delete']
# P1: the residuals, pinned by their exact spelling (owner decision of 2026-12-18: deny the usual spellings, document the rest).
# RESIDUAL_ASK: obfuscated spellings of a denied verb that are ASKED, not denied (a quote, a tab or ${IFS} inside or before the verb, a
# shell -c). RESIDUAL_UNMATCHED: spellings that match no rule at all (the command word itself spelled otherwise, a variable, a pipe).
# The controls for them: the sandbox hides the AWS, GnuPG and SSH credentials from sessions (an S3 delete, a signature or a push cannot
# succeed from one), the owner-only variables, and the guards of the tooling.
RESIDUAL_ASK = [".tools/run ''delete", '.tools/run del"ete"', '.tools/run sync"-"push', 'bash .tools/run\tdelete', '.tools/run$IFS-delete',
                'make\tdelete CHART=x', 'make${IFS}delete CHART=x', 'make\tsync-push', 'make${IFS}sync-push', 'bash -c "make delete CHART=x"',
                "sh -c 'make sync-push'", 'make de"lete" CHART=x', '.tools/run  delete', './sx-helm "synctos3"']
RESIDUAL_UNMATCHED = ["ma''ke delete CHART=x", 'm\\ake delete CHART=x', '/usr/bin/ma?e delete CHART=x', "echo delete | xargs make CHART=x",
                      'm=make; $m delete', ".tools/r''un delete", '.tools/r?n delete']
NOT_ALLOWED = ['make sync-pull', './sx-helm syncfroms3', './sx-helm list', 'bash tests/security/sandbox.sh', 'tests/lasuite/root.sh', '.tools/release-preflight.sh',
               'jq . f', 'git checkout -- .', 'git checkout origin/x -- .tools', 'git branch -D devel', 'git push -qd origin x', 'git push origin devel push', 'git fetch --all',
               'git ls-remote /tmp/x', 'python3 -c x', 'echo x', 'cp x .tools/x', "perl -e 'x' git log", 'git log & rm -rf x']

# P1 v8: one case per base rule that no other case pinned (each case is matched by that rule alone: removing the rule changes its
# verdict). The 22 rules left out are exact twins of another rule (no command is decided by them alone), kept for readability.
PIN_DENY = ['aws s3 sync s3://b/x ./x --delete', 'aws --profile p s3 sync s3://b/x ./x --delete',
           'aws --profile p s3api delete-object --bucket b --key k', 'aws --profile p s3 rb s3://b', 'aws --profile p s3 mv s3://b/a s3://b/b',
           'aws --profile p s3api put-bucket-policy --bucket b --policy file://p', 'aws --profile p s3api put-object --bucket b --key k --body f',
           'aws --profile p iam create-access-key', 'git -C /tmp/x push -f origin devel', 'git -C /tmp/x push -d origin x',
           'git -C /tmp/x push origin :x', 'git -C /tmp/x push origin +devel', 'git push\torigin devel', 'git -C /tmp/x push --pru origin',
           'aws --profile p s3 sync . s3://b', 'aws --profile p s3api copy-object --bucket b --key k --copy-source b/x',
           'git -C /tmp/x push --de origin x', 'git -C /tmp/x push --mi gitlab', 'gh api --method DELETE repos/x/y/branches/devel/protection',
           'gh api repos/x/y/git/refs/heads/devel -X PATCH -f sha=x']
PIN_ASK = ['make -s publish', 'make -s archive', 'git push origin devel', 'git --no-pager push origin devel',
          'git --no-pager tag 1.0', 'git push --follow-tags origin devel', "oc get s''ecret x", 'oc replace -f x.yaml', 'oc edit cm x',
          'git --no-pager config core.pager x', 'git --no-pager update-ref refs/heads/x HEAD',
          'git rebase --exec x HEAD~1', 'export GIT_EXEC_PATH=/tmp/x', 'oc --kubeconfig=/tmp/k get pods',
          '/usr/local/bin/aws s3 rb s3://b',
          '/usr/local/bin/aws s3api delete-object --bucket b --key k', '/usr/local/bin/aws s3api copy-object --bucket b --key k --copy-source b/x',
          '/usr/local/bin/aws s3 sync . s3://b', '/usr/bin/git push --force origin devel', '/usr/bin/git push --mirror gitlab',
          '/usr/bin/git push --delete origin x', 'bash -p Makefile.d/x sync-push', 'make CHART=x release', 'helm push x.tgz',
          'helm --debug push x.tgz', 'helm plugin list', 'helm --debug plugin list', 'git log >>,x']
# P1 v8: one redirection case per character of the redirection asks (">x" and "> " are pinned above)
PIN_REDIRECT = ['git log >%sf' % c for c in 'abcdefghijklmnopqrstuvwyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.~"\'$\\']
# P1 v8: a subshell or a group holding a denied verb. Claude Code documents that it checks the commands inside a subshell (deny), this
# was not verified on a live session; the ask on "(" and "{" holding make or the tooling makes "asked" the floor either way.
SUBSHELL_VERB = ['(make delete CHART=x)', '{ make sync-push; }', '(.tools/run delete)', '{ .tools/run sync-push; }']
# P1 v8: writing a file by a spelling that no redirection ask covers (a glob target, ">&file", dd, cp). The auto mode decides them, like
# every Bash writer (cp, sed -i, an interpreter): the Edit and Write denies do not cover Bash writers, the sandbox is the control.
RESIDUAL_WRITE = ['echo x >?akefile', 'echo x >*akefile', 'echo x >[M]akefile', 'echo x >{Makefile,}', 'echo x >!(x)akefile', 'echo x >&Makefile',
                  'echo x | dd of=Makefile', 'cp x Makefile']
# P1 v9: ">|" (noclobber override) and the extglob forms ">@(...)" and ">+(...)" ask; the characters ? * [ { ! after ">" have no rule: they
# are glob syntax for some matchers, and a rule holding them could match every redirection, "2>&1" included
REDIRECT_V9 = ['echo x >|Makefile', 'echo x >|makefile', 'git log >|x', 'echo x 1>|Makefile', 'echo x >@(Makefile)', 'echo x >+(Makefile)', 'git log >@x']
# P1 v8: line-check (new-major-line) reads only: free through make, asked through the router like every router call
ROUTER_READONLY = ['.tools/run line-check', 'LINE=21 .tools/run line-check']
# P1c: git update-index can mark a file assume-unchanged or skip-worktree, which hides an edit from `git diff HEAD` and so from the
# checks that the pin and docs/pgp_keys.asc are the committed ones: asked, in every form (a wrapper, git -C, an option before the verb).
UPDATE_INDEX_ASK = ['git update-index --assume-unchanged .tools/config', 'git update-index --skip-worktree docs/pgp_keys.asc',
                    'git --no-pager update-index --no-assume-unchanged x', 'env GIT_DIR=.git git update-index --refresh', 'nice git update-index --really-refresh']
# P1d: make reads MAKEFLAGS and GNUMAKEFLAGS from the environment, and a variable carried there has the origin "command line" (the
# Makefile cannot tell GROUP= in it from the command line): every spelling that sets, appends, exports, declares or reads it is asked.
MAKEFLAGS_ASK = ['MAKEFLAGS+=GROUP=all make status', 'export MAKEFLAGS; make list', 'printf -v MAKEFLAGS %s GROUP=all',
                 'read -r MAKEFLAGS', 'declare -x MAKEFLAGS', 'typeset -x GNUMAKEFLAGS', 'export GNUMAKEFLAGS+=x; make status',
                 'env GNUMAKEFLAGS+=x make list']
# P1 v10: the router path in quotes, as the Makefile builds it (`/bin/bash -p '<repo>/.tools/run' <verb>`), then delete or sync-push: denied.
# MAKECMDGOALS from the environment is expanded by make (a value with $(shell ...) runs before the router): asked.
QUOTED_ROUTER_DENY = ["/bin/bash -p '/abs/repo/.tools/run' delete", '/bin/bash -p "/abs/repo/.tools/run" sync-push', '/bin/bash -p "/abs/repo/.tools/run" delete', "bash '.tools/run' delete",
                      "'.tools/run' sync-push", "CHART=x RELEASE_CONFIRM_S3_DELETE=yes /bin/bash -p '/abs/repo/.tools/run' delete",
                      'RELEASE_CONFIRM_S3_PUSH=yes make sync-push', 'make sync-push RELEASE_CONFIRM_S3_PUSH=yes']
MAKECMDGOALS_ASK = ['MAKECMDGOALS=x make info', "MAKECMDGOALS='${shell id}' make release", 'env MAKECMDGOALS=y make lint CHART=x', 'export MAKECMDGOALS=z']
# P1e (owner decision of 2026-12-19): every git push asks, a branch push included (it publishes: a push to devel deploys through the Argo CD
# Applications that track it), plain, behind a wrapper or with an option before the verb; the forms that overwrite or delete remote refs stay denied.
PUSH_ASK = ['git push origin devel', 'git push -q origin devel master stable', 'git push gitlab stable', 'env git push origin devel',
            'git --no-pager push origin devel', 'nice timeout 60 git push -q gitlab devel', 'git -c core.askPass=x push origin devel',
            # a bare push (no argument after the verb) sends the current branch to its upstream: asked too, with an option before the verb
            'git push', 'git --no-pager push', 'git -P push', 'git --bare push', 'git --git-dir=.git push', 'git --work-tree=. push',
            'env git --no-pager push', 'nice git -P push']
# P1e: the rule git * push* also asks on a later word that starts with push (git stash push, a path or a branch named push...): accepted,
# asking is the safe side and these are rare; pinned so that a narrower rule is a deliberate change.
PUSH_OVERMATCH_ASK = ['git stash push -m x', 'git log -- pushed.txt', 'git checkout pushfix']
# P1e: no longer asked, the auto mode decides them: local history and work-tree changes (a sandboxed session cannot write .git, the owner's
# auto mode decides in his terminal) and helm reads that neither touch a cluster nor run code. The git forms that run code stay asked.
FREED = ['git commit -q -m x', 'git merge -q --no-edit devel', 'git am --keep-non-patch -q x.patch', 'git --no-pager commit -m x',
         'git --no-pager merge master', 'git --no-pager am x.patch', 'env git commit -m x', 'nice git merge devel', 'git reset --hard HEAD~3',
         'git --no-pager reset --hard HEAD~1', 'git apply --check --apply x.patch', 'git diff --no-index a b',
         'helm template x c --output-dir /tmp/x', 'helm template x oci://example.com/c', 'helm repo add x https://example.com/charts',
         'helm template x charts/x --set-file a=/tmp/f']

for label, cmds, want in (('denied', DENY, {'deny'}), ('asked or denied', ASK, {'ask', 'deny'}), ('asked only, never denied (tag-stable)', TAG_STABLE_ASK, {'ask'}), ('not allowed', NOT_ALLOWED + FORMER_ALLOW, {'prompt', 'ask', 'deny'}),
                          ('free (read-only make targets, no rule)', FREE, {'prompt'}), ('free (reading and searching, no rule)', FREE_READS, {'prompt'}),
                          ('asked, not denied (reading the router)', READ_ROUTER, {'ask'}),
                          ('residual: asked, not denied (obfuscated spellings)', RESIDUAL_ASK, {'ask'}),
                          ('residual: no rule (named, see the controls above)', RESIDUAL_UNMATCHED, {'prompt'}),
                          ('denied, each by its own base rule', PIN_DENY, {'deny'}), ('asked, each by its own base rule', PIN_ASK + PIN_REDIRECT, {'ask'}),
                          ('asked or denied (a subshell or group holding a denied verb)', SUBSHELL_VERB, {'ask', 'deny'}),
                          ('residual: a file written by a spelling no redirection ask covers', RESIDUAL_WRITE, {'prompt'}),
                          ('asked (noclobber and extglob redirections)', REDIRECT_V9, {'ask'}),
                          ('asked, not denied (a read-only verb through the router)', ROUTER_READONLY, {'ask'}),
                          ('denied (the router path in quotes, as the Makefile writes it)', QUOTED_ROUTER_DENY, {'deny'}),
                          ('asked (MAKECMDGOALS, which make expands from the environment)', MAKECMDGOALS_ASK, {'ask'}),
                          ('asked (git update-index, which can hide an edit from git diff)', UPDATE_INDEX_ASK, {'ask', 'deny'}),
                          ('asked (every spelling of MAKEFLAGS and GNUMAKEFLAGS, which make reads from the environment)', MAKEFLAGS_ASK, {'ask'}),
                          ('asked (every git push, P1e)', PUSH_ASK, {'ask'}),
                          ('asked by the push rule, accepted over-match (P1e)', PUSH_OVERMATCH_ASK, {'ask'}),
                          ('no rule since P1e (the auto mode decides)', FREED, {'prompt'})):
    bad = [c + ' -> ' + effective(c) for c in cmds if effective(c) not in want]
    check(not bad, '%d commands %s%s' % (len(cmds), label, (' (wrong: %s)' % '; '.join(bad[:3])) if bad else ''))

check(set(settings) == {'permissions'} and set(perm) <= {'allow', 'ask', 'deny', 'additionalDirectories'},
      'the settings hold only permissions (allow, ask, deny, additionalDirectories): no sandbox, hooks, statusLine, MCP or other key')
check(perm.get('allow') == [], 'the allow list is empty (every command that is neither asked nor denied is decided by the auto mode)')
check(len(perm.get('ask', [])) == 330 and len(perm.get('deny', [])) == 222, 'P1e: 330 asks and 222 denies (%d, %d)' % (len(perm.get('ask', [])), len(perm.get('deny', []))))
check(not [k for k in ('hooks', 'apiKeyHelper', 'awsAuthRefresh', 'awsCredentialExport', 'otelHeadersHelper') if k in settings], 'no hooks or credential helpers in the repository settings')
base_ask = [r for r in perm.get('ask', []) if r.startswith('Bash(') and not r.startswith('Bash(*')]
base_deny = [r for r in perm.get('deny', []) if r.startswith('Bash(') and not r.startswith('Bash(*')]
check(all('Bash(* %s' % r[5:] in perm.get('ask', []) for r in base_ask), 'each asked rule also asks behind a wrapper (%d)' % len(base_ask))
check(len(base_deny) >= 40 and all('Bash(* %s' % r[5:] in perm.get('deny', []) for r in base_deny), 'each denied rule also denies behind a wrapper (%d)' % len(base_deny))
TRUSTED = ['/.tools/**', '/.claude/**', '/Makefile', '/sx-helm', '/CLAUDE.md', '/.git/**', '/tests/**', '/.github/**', '/docs/pgp_keys.asc', '/docs/repos/**', '/.readthedocs.yaml', '/mkdocs.yml',
           '**/.git/**', '/.gitlab-ci.yml', '/.gitlab/**', '/argocd/**', '/.reposync/**', '**/CLAUDE.md', '/.mcp.json', '/docs/install/**', '/artifacthub-repo.yml', '/.gitattributes', '/.gitmodules',
           '/docs/ga.js', '/docs/_config.yml', '/docs/adr/**', '/.vscode/**', '/.envrc', '/.devcontainer/**', '/.pre-commit-config.yaml', '/.githooks/**', '/platform/**', '/GNUmakefile', '/makefile']
check(all('%s(%s)' % (t, p) in perm.get('deny', []) for t in ('Edit', 'Write') for p in TRUSTED), 'Edit and Write are denied on the trusted tooling (%d paths, project-relative)' % len(TRUSTED))
check('defaultMode' not in perm and 'defaultMode' not in settings, 'no defaultMode in the repository settings (the owner sets it in his own settings)')
check(perm.get('additionalDirectories', []) == [], 'no additionalDirectories (a crafted .git under /tmp is out of reach of the file tools)')
check('/home/' not in raw and 'env' not in settings, 'no home path and no env block in the repository settings (machine paths belong to the local file)')
names = [l for l in tracked.splitlines() if not l.startswith('git-exit:')]
check('git-exit:0' in tracked.splitlines()[-1:] and not [n for n in names if re.search(r'settings\.local\.json|\.local\.', n)], 'git ls-files .claude lists no local permission file')
check(ignored.splitlines()[-1:] == ['exit:0'], '.claude/settings.local.json is ignored by git')
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
