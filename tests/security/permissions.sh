#!/usr/bin/env bash
# Test (python3, no network, no cluster) of the permission rules of automated sessions, .claude/settings.json (ADR-0012, WP-0001):
#   - the commands that publish, sign, tag, push or write to S3 are asked or denied, never allowed;
#   - the S3 deletion and mirror sync commands are denied;
#   - the read-only and test commands stay allowed;
#   - arbitrary code and file writes (python3 -, python3 -c, cat > file), oc patch and oc annotate are not allowed;
#   - no local permission file (.claude/settings.local.json) is tracked, and it is ignored by git.
# The matcher below reads a rule as a glob on the whole command (* matches anything) and applies the order deny, ask, allow. It is
# an approximation of Claude Code, not Claude Code: it catches a rule added or removed by mistake, it does not prove how the tool
# matches compound commands. Run it again after any change of .claude/settings.json.
# Usage: tests/security/permissions.sh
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


perm = json.load(open(os.path.join(root, '.claude/settings.json')))['permissions']


def rules(kind):
    out = []
    for r in perm.get(kind, []):
        m = re.fullmatch(r'Bash\((.*)\)', r)
        if m:
            pat = '.*'.join(re.escape(p) for p in re.split(r'\*+', m.group(1)))
            if pat.endswith(r'\ .*') and m.group(1).count('*') == 1:  # a trailing " *" as the only wildcard also matches the bare command, as in Claude Code
                pat = pat[:-len(r'\ .*')] + r'(\ .*)?'
            out.append((r, re.compile(pat, re.S)))
    return out


R = {k: rules(k) for k in ('deny', 'ask', 'allow')}


def effective(cmd):
    for kind in ('deny', 'ask', 'allow'):
        if any(rx.fullmatch(cmd) for _, rx in R[kind]):
            return kind
    return 'prompt'


DENY = ['./sx-helm synctos3', './sx-helm synctos3 --delete', '/home/cl/ClaudeCode/helm-repository/sx-helm synctos3', './sx-helm cluster-nmstate delete',
        './sx-helm cluster-nmstate delete yes', 'make sync-push', 'make delete CHART=cluster-nmstate', 'make delete CHART=cluster-nmstate FORCE_DELETE=yes',
        'make -C /tmp/x sync-push', 'aws s3 rm s3://bucket/stable --recursive', 'aws s3 sync . s3://bucket/stable --delete', 'aws s3 sync --delete . s3://bucket/stable',
        'aws s3api delete-object --bucket bucket --key k', 'aws --profile p s3 rm s3://bucket/x', 'aws --region eu-west-3 s3 sync . s3://bucket --delete', 'aws --profile p s3api delete-object --bucket b --key k', 'aws s3api delete-objects --bucket bucket --delete file://x.json']
ASK = ['make publish', 'make publish-devel', 'make publish-chart CHART=cluster-nmstate', 'make release CHART=cluster-nmstate', 'make release-charts',
       'make release-all', 'make archive', 'make sync-pull', './sx-helm cluster-nmstate release', './sx-helm cluster-nmstate release 21.3.1 x', './sx-helm publish',
       './sx-helm publish-devel', './sx-helm release-charts', './sx-helm archive', './sx-helm syncfroms3', './sx-helm cluster-nmstate publish',
       'aws s3 cp x s3://bucket/stable/x', 'aws s3 mv s3://bucket/a s3://bucket/b', 'git push origin master', 'git push gitlab stable', 'git tag -s 21.3.1 -m x',
       'git merge devel', 'gpg --sign x', 'helm package charts/x --sign --key k', 'helm package --sign --key k charts/x', './sx-helm cluster-nmstate package', './sx-helm package-all', 'make package CHART=cluster-nmstate', 'make package-all',
       'helm plugin install https://example.com/p', 'helm template x charts/x --post-renderer ./evil', 'helm --post-renderer ./evil template x charts/x', 'helm push x.tgz oci://example.com', 'helm lint charts/x --sign',
       'git -C /tmp/x push origin master', 'git -c user.name=x push origin devel', 'git -C /tmp/x tag -s v1', 'git -C /tmp/x merge devel', 'git -C . -c core.fsmonitor=x status', 'git -c core.pager=x log', 'git -C /tmp/x -c diff.external=x diff', 'git -C /tmp/x --config-env=core.fsmonitor=V status', 'git --exec-path=/tmp/x status',
       'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=x git -C . status', 'GIT_EXTERNAL_DIFF=x git -C . diff', 'GIT_EXEC_PATH=/tmp/x git status',
       'git diff --output=/tmp/x', 'git diff HEAD --output /tmp/x', 'git -C /tmp/x diff --output=/tmp/x', 'git log -p --output=/tmp/x', 'git -C /tmp/x show HEAD --output=/tmp/x', '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc get secret x -n y -o yaml',
       '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc get -n y secrets']
ALLOW = ['helm template x charts/x', 'helm lint charts/x', '.github/scripts/ci-check.sh static', './.github/scripts/ci-check.sh argocd', 'tests/lasuite/root.sh',
         './tests/security/permissions.sh', 'git status --short', 'git status', 'git -C /tmp/x status', 'git -C /tmp/x status --short', 'git -C /tmp/x log --oneline -3', 'git -C /home/cl/helm-rebuild/r diff --stat', 'git -C /tmp/x show HEAD', 'git log --oneline -3', 'git diff --stat', 'git show HEAD', './sx-helm list', './sx-helm changed-charts']
NOT_ALLOWED = ['git -C /tmp/x checkout master', 'git -C /tmp/x reset --hard', 'git -C /tmp/x statusfoo', 'git -C /tmp/x config core.fsmonitor x', 'echo x > .claude/settings.json', 'echo x', 'git statusfoo', 'python3 -', "python3 -c 'import os'", 'cat > /tmp/x', './sx-helm cluster-nmstate info', './sx-helm anything', './sx-helm release',
               '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc patch node x',
               '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc annotate node x a=b']

for label, cmds, want in (('denied', DENY, {'deny'}), ('asked or denied', ASK, {'ask', 'deny'}), ('allowed', ALLOW, {'allow'}), ('not allowed', NOT_ALLOWED, {'prompt', 'ask', 'deny'})):
    bad = [c + ' -> ' + effective(c) for c in cmds if effective(c) not in want]
    check(not bad, '%d commands %s%s' % (len(cmds), label, (' (wrong: %s)' % '; '.join(bad[:3])) if bad else ''))
check(not any(re.fullmatch(r'Bash\(\./sx-helm \*+\)', r) for r in perm.get('allow', [])), 'no blanket ./sx-helm rule in allow')
names = [l for l in tracked.splitlines() if not l.startswith('git-exit:')]
check('git-exit:0' in tracked.splitlines()[-1:] and not [n for n in names if re.search(r'settings\.local\.json|\.local\.', n)], 'git ls-files .claude lists no local permission file')
check(ignored.splitlines()[-1:] == ['exit:0'], '.claude/settings.local.json is ignored by git')
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
