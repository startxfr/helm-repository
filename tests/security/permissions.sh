#!/usr/bin/env bash
# Test (python3, no network, no cluster) of the permission rules of automated sessions, .claude/settings.json (ADR-0012), in the model the owner
# chose on 2026-12-13 ("empty allow"):
#   - allow is EMPTY: an allow rule with free arguments runs code through shell features (process substitution, redirections with globs,
#     quotes inside option names, a crafted .git in another directory), so every command that is neither asked nor denied is decided by the
#     auto mode;
#   - the release tooling typed directly, git am/merge/commit, signing and tags, aws, Secret reads, cluster writes, kubectl, helm install/upgrade/
#     uninstall/push/plugin/--post-renderer and remote charts, the git forms that write or run code, command substitution ($( ) and backticks)
#     and any redirection to a file (2>&1 stays free) ask;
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
        elif ch in ';|\n':
            parts.append(cur)
            cur = ''
        elif ch == '&' and not (i and cmd[i - 1] in '<>') and not cmd.startswith('&>', i):
            parts.append(cur)
            cur = ''
        else:
            cur += ch
        i += 1
    parts.append(cur)
    return [p.strip() for p in parts if p.strip()] or [cmd]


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
        'aws s3control put-public-access-block', 'aws s3 website s3://b']
ASK = ['make release CHART=x', 'make release-charts', 'make release-all', 'make publish', 'make package CHART=x', 'make archive', 'INTERACTIVE=false VERSION=1.2.3 make release CHART=x',
       './sx-helm cluster-x release', './sx-helm publish', './sx-helm x package', './sx-helm archive', 'git am --keep-non-patch -q x.patch', 'git merge -q --no-edit devel',
       'git commit -q -m x', 'git -C /tmp/x merge devel', 'gpg --sign x', 'GNUPGHOME=/tmp/g gpg --sign x', 'git tag -s v -m x', 'git -C . tag', 'helm package charts/x --sign --key k',
       'git push -q origin refs/tags/21.3.477', 'git push --tags origin', 'git push origin HEAD:refs/tags/x',
       'aws s3 ls', 'env aws s3 ls', 'oc get secret x -o yaml', 'oc get -n x secrets', 'oc get -n x SECRETS', 'oc get Secret x', 'oc get --raw /api', 'oc get pods --server https://x',
       'oc get pods --token t', 'oc extract secret/x', 'oc create secret generic d --from-file=a=b', 'oc apply -f x.yaml', 'oc delete pod x', 'oc patch node x', 'oc annotate secret x a=b',
       'oc label secret x a-', 'oc set data secret/x --from-file=a=b', 'oc adm policy add-cluster-role-to-user cluster-admin u', 'oc exec pod -- sh', 'oc rsh pod',
       'oc debug node/x', 'oc cp f pod:/x', 'oc scale deploy x --replicas=0', 'oc rollout restart deploy/x', 'kubectl get pods', 'helm install x c', 'helm upgrade x c',
       'helm uninstall x', 'helm template x c --dry-run=server', 'helm template x c --validate', 'helm template x c --output-dir /tmp/x', 'helm template x oci://example.com/c',
       'helm push x.tgz oci://example.com', 'helm plugin install https://example.com/p', 'helm template x c --post-renderer ./evil',
       'git -C . status', 'git -C /tmp/x log', 'git config core.fsmonitor x push', 'git reset --hard HEAD~3 push', 'git update-ref refs/heads/stable HEAD',
       'git apply --check --apply x.patch', 'git -c core.pager=x log', 'git diff --output=/tmp/x', 'git log --config-env=a=b', 'git --exec-path=/tmp/x status',
       'git fetch --upload-pack=/tmp/x origin', 'git ls-remote -u /tmp/x origin', 'git push --receive-pack=/tmp/x origin devel', 'git diff --no-index a b',
       'GIT_CONFIG_COUNT=1 git status', 'GIT_EXTERNAL_DIFF=x git diff', 'MAKEFLAGS=--eval=x make sync-pull',
       'git log $(id)', 'git log `id`', 'git log -1 --format=x > ~/.config/git/config', 'git rev-parse --git-dir > .claude/settings.json', 'git log > .cla*/x',
       'git log >> x', 'git log >x', 'git status 2>/dev/null', 'git log | tee .tools/x', 'git show HEAD:x | tee -a ~/.ssh/authorized_keys', 'git log > "x"',
       '/usr/local/bin/aws s3 rm s3://b/x', 'python3 -m awscli s3 mv s3://b/a s3://b/b', 'bash -c "aws s3api put-object --bucket b"', 'routerSyncToS3', 'x routerChartDelete y',
       'xargs git push --force', 'env -i make sync-push']
ALLOW = []
FORMER_ALLOW = ['git status', 'git status --short', 'git log --oneline -3', 'git log 2>&1', 'git diff --stat', 'git show HEAD', 'git rev-parse --short HEAD', 'git cat-file -t x',
         'git verify-tag --raw 21.3.476', 'git patch-id --stable', 'git for-each-ref refs/tags', 'git describe --tags', 'git branch --show-current', 'git fetch -q origin',
         'git fetch origin', 'git fetch -q origin --tags', 'git ls-remote origin refs/heads/devel', 'git ls-remote gitlab refs/tags/21.3.476', 'git checkout devel',
         'git checkout -q stable', 'git push origin devel', 'git push -q origin devel master stable', 'git push gitlab stable', 'git push -q gitlab devel master',
         'helm template x charts/x -f v.yaml', 'helm lint charts/x', 'helm show values charts/x', 'helm verify x.tgz', 'oc get pods -n x', 'sha256sum x.patch', 'sleep 5', 'cat']
NOT_ALLOWED = ['make sync-pull', './sx-helm syncfroms3', './sx-helm list', 'bash tests/security/sandbox.sh', 'tests/lasuite/root.sh', '.tools/release-preflight.sh',
               'jq . f', 'git checkout -- .', 'git checkout origin/x -- .tools', 'git branch -D devel', 'git push -qd origin x', 'git push origin devel push', 'git fetch --all',
               'git ls-remote /tmp/x', 'python3 -c x', 'echo x', 'cp x .tools/x', "perl -e 'x' git log", 'git log & rm -rf x']

for label, cmds, want in (('denied', DENY, {'deny'}), ('asked or denied', ASK, {'ask', 'deny'}), ('not allowed', NOT_ALLOWED + FORMER_ALLOW, {'prompt', 'ask', 'deny'})):
    bad = [c + ' -> ' + effective(c) for c in cmds if effective(c) not in want]
    check(not bad, '%d commands %s%s' % (len(cmds), label, (' (wrong: %s)' % '; '.join(bad[:3])) if bad else ''))

check(set(settings) == {'permissions'} and set(perm) <= {'allow', 'ask', 'deny', 'additionalDirectories'},
      'the settings hold only permissions (allow, ask, deny, additionalDirectories): no sandbox, hooks, statusLine, MCP or other key')
check(perm.get('allow') == [], 'the allow list is empty (every command that is neither asked nor denied is decided by the auto mode)')
check(not [k for k in ('hooks', 'apiKeyHelper', 'awsAuthRefresh', 'awsCredentialExport', 'otelHeadersHelper') if k in settings], 'no hooks or credential helpers in the repository settings')
base_ask = [r for r in perm.get('ask', []) if r.startswith('Bash(') and not r.startswith('Bash(*')]
base_deny = [r for r in perm.get('deny', []) if r.startswith('Bash(') and not r.startswith('Bash(*')]
check(all('Bash(* %s' % r[5:] in perm.get('ask', []) for r in base_ask), 'each asked rule also asks behind a wrapper (%d)' % len(base_ask))
check(len(base_deny) >= 40 and all('Bash(* %s' % r[5:] in perm.get('deny', []) for r in base_deny), 'each denied rule also denies behind a wrapper (%d)' % len(base_deny))
TRUSTED = ['/.tools/**', '/.claude/**', '/Makefile', '/sx-helm', '/CLAUDE.md', '/.git/**', '/tests/**', '/.github/**', '/docs/pgp_keys.asc', '/docs/repos/**', '/.readthedocs.yaml', '/mkdocs.yml',
           '**/.git/**', '/.gitlab-ci.yml', '/.gitlab/**', '/argocd/**', '/.reposync/**', '**/CLAUDE.md', '/.mcp.json', '/docs/install/**', '/artifacthub-repo.yml', '/.gitattributes', '/.gitmodules',
           '/docs/ga.js', '/docs/_config.yml', '/docs/adr/**', '/.vscode/**', '/.envrc', '/.devcontainer/**', '/.pre-commit-config.yaml', '/.githooks/**', '/platform/**']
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
