#!/usr/bin/env bash
# Test (python3, no network, no cluster) of the permission rules of automated sessions, .claude/settings.json (ADR-0012, WP-0001), in the model
# chosen by the owner on 2026-12-12:
#   - signing (gpg, git tag, helm --sign), the tooling that releases, packages, archives or publishes, aws, helm push/plugin/--post-renderer, git
#     configuration injection (-c, --output, --config-env, --exec-path, GIT_* variables), git merge and Secret reads (oc get secret) are asked;
#   - git push, make sync-pull and ./sx-helm syncfroms3 are allowed (a session can push and refresh the local mirror without a prompt);
#   - the S3 deletion and mirror upload commands (make sync-push, make delete, aws s3 rm, aws s3 sync --delete, ...) and the git push forms that
#     overwrite or delete remote refs (--force, -f, --delete, -d, :ref, +ref, --mirror, --prune) are denied, alone or in a compound command, and
#     deny wins; a plain push of a branch or a tag is allowed;
#   - the read-only and test commands stay allowed;
#   - arbitrary code and file writes (python3 -, python3 -c, cat > file), oc patch and oc annotate are not allowed;
#   - no local permission file (.claude/settings.local.json) is tracked, and it is ignored by git.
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


def simple(cmd):
    for kind in ('deny', 'ask', 'allow'):
        if any(rx.fullmatch(cmd) for _, rx in R[kind]):
            return kind
    return 'prompt'


def effective(cmd):
    # Claude Code checks each command of a compound one (&&, ||, ;, |) on its own: one denied part denies the whole, else one asked part asks,
    # and the whole is allowed only when every part is. A single command is checked as it is.
    parts = [p.strip() for p in re.split(r'&&|\|\||;|\|', cmd) if p.strip()] or [cmd]
    kinds = [simple(p) for p in parts]
    for kind in ('deny', 'ask', 'prompt'):
        if kind in kinds:
            return kind
    return 'allow'


DENY = ['./sx-helm synctos3', './sx-helm synctos3 --delete', '/home/cl/ClaudeCode/helm-repository/sx-helm synctos3',
        './sx-helm cluster-nmstate delete', './sx-helm cluster-nmstate delete yes', 'make sync-push', 'make delete CHART=cluster-nmstate',
        'make delete CHART=cluster-nmstate FORCE_DELETE=yes', 'make -C /tmp/x sync-push', 'aws s3 rm s3://bucket/stable --recursive',
        'aws s3 sync . s3://bucket/stable --delete', 'aws s3 sync --delete . s3://bucket/stable', 'aws s3api delete-object --bucket bucket --key k',
        'aws --profile p s3 rm s3://bucket/x', 'aws --region eu-west-3 s3 sync . s3://bucket --delete',
        'aws --profile p s3api delete-object --bucket b --key k', 'aws s3api delete-objects --bucket bucket --delete file://x.json',
        'cd /tmp/x && make sync-push', 'true; make delete CHART=x', 'cd /tmp/x && aws s3 rm s3://b/x', 'git push --force origin devel',
        'git push -f origin devel', 'git push origin devel --force', 'git push origin devel -f', 'git push --force-with-lease origin devel',
        'git push origin devel --force-with-lease=devel:abc', 'git push --force-if-includes origin devel', 'git -C /tmp/x push --force origin devel',
        'git -C /tmp/x push origin devel -f', 'git push --delete origin old', 'git push -d origin old', 'git push origin --delete old',
        'git push origin :old', 'git push origin :refs/tags/21.3.1', 'git -C /tmp/x push origin :old', 'git -C /tmp/x push --delete origin old',
        'git push origin +devel', 'git push origin +devel:master', 'git push gitlab +HEAD:stable', 'git push --mirror gitlab',
        'git push --prune origin', 'git push origin devel && git push --force origin master', 'cd /tmp/x && git push -f origin devel',
        'true; git push origin :old', 'git push origin devel | git push --delete origin x']
ASK = ['make publish', 'make publish-devel', 'make publish-chart CHART=cluster-nmstate', 'make release CHART=cluster-nmstate', 'make release-charts',
       'make release-all', 'make archive', './sx-helm cluster-nmstate release', './sx-helm cluster-nmstate release 21.3.1 x', './sx-helm publish',
       './sx-helm publish-devel', './sx-helm release-charts', './sx-helm archive', './sx-helm cluster-nmstate publish',
       'aws s3 cp x s3://bucket/stable/x', 'aws s3 mv s3://bucket/a s3://bucket/b', 'git tag -s 21.3.1 -m x', 'git merge devel', 'gpg --sign x',
       'helm package charts/x --sign --key k', 'helm package --sign --key k charts/x', './sx-helm cluster-nmstate package', './sx-helm package-all',
       'make package CHART=cluster-nmstate', 'make package-all', 'helm plugin install https://example.com/p',
       'helm template x charts/x --post-renderer ./evil', 'helm --post-renderer ./evil template x charts/x', 'helm push x.tgz oci://example.com',
       'helm lint charts/x --sign', 'git -c user.name=x push origin devel', 'git -C /tmp/x tag -s v1', 'git -C /tmp/x merge devel',
       'git -C . -c core.fsmonitor=x status', 'git -c core.pager=x log', 'git -C /tmp/x -c diff.external=x diff',
       'git -C /tmp/x --config-env=core.fsmonitor=V status', 'git --exec-path=/tmp/x status',
       'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=x git -C . status', 'GIT_EXTERNAL_DIFF=x git -C . diff',
       'GIT_EXEC_PATH=/tmp/x git status', 'git diff --output=/tmp/x', 'git diff HEAD --output /tmp/x', 'git -C /tmp/x diff --output=/tmp/x',
       'git log -p --output=/tmp/x', 'git -C /tmp/x show HEAD --output=/tmp/x',
       '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc get secret x -n y -o yaml',
       '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc get -n y secrets',
       'make archive-legacy', 'git -C . tag -s x', 'git -C . tag', 'cd /tmp/x && make release CHART=cluster-nmstate', 'cd /tmp/x && make publish',
       'cd /tmp/x && make archive', 'cd /tmp/x && ./sx-helm archive', 'cd /tmp/x && ./sx-helm cluster-nmstate release',
       'cd /tmp/x && ./sx-helm cluster-nmstate package', 'cd /tmp/x && git tag -s v1', 'cd /tmp/x && gpg --sign x',
       'cd /tmp/x && aws s3 cp x s3://bucket/x', 'cd /tmp/x && helm package charts/x --sign --key k',
       'cd /tmp/x && helm template x charts/x --post-renderer ./evil', 'true && oc get secret x', 'cd /tmp/x && helm push x.tgz oci://example.com',
       'helm --debug push x.tgz oci://example.com', 'helm --kube-context c plugin install https://example.com/p',
       'cd /tmp/x && helm plugin install https://example.com/p', 'cd /tmp/x && ./sx-helm -v archive']
ALLOW = ['helm template x charts/x', 'helm lint charts/x', '.github/scripts/ci-check.sh static', './.github/scripts/ci-check.sh argocd',
         'tests/lasuite/root.sh', './tests/security/permissions.sh', 'git status --short', 'git status', 'git -C /tmp/x status',
         'git -C /tmp/x status --short', 'git -C /tmp/x log --oneline -3', 'git -C /home/cl/helm-rebuild/r diff --stat', 'git -C /tmp/x show HEAD',
         'git log --oneline -3', 'git diff --stat', 'git show HEAD', './sx-helm list', './sx-helm changed-charts', 'make sync-pull',
         './sx-helm syncfroms3', 'git push origin master', 'git push gitlab stable', 'git -C /tmp/x push origin master', 'git push --tags origin',
         'git push origin devel', 'git push origin 21.3.473', 'git push -u origin feature-fix', 'git push origin HEAD:devel',
         'git push --follow-tags origin devel', 'git push origin refs/tags/21.3.473', 'git -C /tmp/x push origin devel',
         'git -C /tmp/x push origin 21.3.473', 'git push --dry-run origin devel', 'git push origin devel feature-force',
         'git push origin feature-helm-push', 'git push origin helm-repository', 'git -C /tmp/x push origin helm-plugin']
NOT_ALLOWED = ['git -C /tmp/x checkout master', 'git -C /tmp/x reset --hard', 'git -C /tmp/x statusfoo', 'git -C /tmp/x config core.fsmonitor x', 'echo x > .claude/settings.json', 'echo x', 'git statusfoo', 'python3 -', "python3 -c 'import os'", 'cat > /tmp/x', './sx-helm cluster-nmstate info', './sx-helm anything', './sx-helm release',
               '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc patch node x',
               '/home/cl/.vscode-oss/extensions/redhat.vscode-openshift-connector-1.21.1-linux-x64/out/tools/linux/oc annotate node x a=b']

for label, cmds, want in (('denied', DENY, {'deny'}), ('asked or denied', ASK, {'ask', 'deny'}), ('allowed', ALLOW, {'allow'}), ('not allowed', NOT_ALLOWED, {'prompt', 'ask', 'deny'})):
    bad = [c + ' -> ' + effective(c) for c in cmds if effective(c) not in want]
    check(not bad, '%d commands %s%s' % (len(cmds), label, (' (wrong: %s)' % '; '.join(bad[:3])) if bad else ''))
FORCED = ['git push --force origin devel', 'git push origin devel -f', 'git push --force-with-lease origin devel', 'git push origin +devel', 'git push --delete origin old', 'git push origin :old',
          'git -C /tmp/x push --force origin devel', 'git -C /tmp/x push origin :old', 'git push --mirror gitlab', 'git push --prune origin']
unmatched = [c for c in FORCED if not any(rx.fullmatch(c) for _, rx in R['allow'])]
check(not unmatched and all(effective(c) == 'deny' for c in FORCED), 'force and delete pushes match an allow rule (git push*, git * push*) and are still denied: deny wins (%d forms)' % len(FORCED))
REQUIRED_ASK = ['Bash(gpg *)', 'Bash(git tag*)', 'Bash(git * tag*)', 'Bash(helm *--sign*)', 'Bash(*helm *--sign*)', 'Bash(*oc get *secret*)', 'Bash(aws *)', 'Bash(make publish*)',
                'Bash(make *publish*)', 'Bash(*sx-helm *publish*)', 'Bash(make release*)', 'Bash(make *release*)', 'Bash(*sx-helm *release*)', 'Bash(make *package*)',
                'Bash(*sx-helm *package*)', 'Bash(make archive*)', 'Bash(make *archive*)', 'Bash(*sx-helm archive*)', 'Bash(*sx-helm *archive*)', 'Bash(*helm push*)', 'Bash(helm * push*)', 'Bash(*helm plugin*)', 'Bash(helm * plugin*)', 'Bash(helm push*)', 'Bash(helm plugin*)',
                'Bash(helm *--post-renderer*)', 'Bash(*helm *--post-renderer*)', 'Bash(git merge*)', 'Bash(git * merge*)', 'Bash(git *-c *)', 'Bash(git *--output*)',
                'Bash(git *--config-env*)', 'Bash(git *--exec-path*)', 'Bash(*GIT_CONFIG*)', 'Bash(*GIT_EXTERNAL_DIFF*)', 'Bash(*GIT_EXEC_PATH*)']
check([r for r in REQUIRED_ASK if r not in perm.get('ask', [])] == [], 'the %d rules that must ask are all in ask (%s missing)' % (len(REQUIRED_ASK), ', '.join(r for r in REQUIRED_ASK if r not in perm.get('ask', [])) or 'none'))
check(len(perm.get('deny', [])) == 28, 'the deny list has its 28 rules (12 for S3 and the mirror, 16 for force push and remote ref deletion)')
check(not [r for r in perm.get('allow', []) if re.search(r'release|publish|archive|package|tag|gpg|aws|secret|sync-\*|sync-push|delete', r)], 'no allow rule names a release, publish, archive, package, tag, gpg, aws, Secret or delete command')
check(not any(re.fullmatch(r'Bash\(\./sx-helm \*+\)', r) for r in perm.get('allow', [])), 'no blanket ./sx-helm rule in allow')
names = [l for l in tracked.splitlines() if not l.startswith('git-exit:')]
check('git-exit:0' in tracked.splitlines()[-1:] and not [n for n in names if re.search(r'settings\.local\.json|\.local\.', n)], 'git ls-files .claude lists no local permission file')
check(ignored.splitlines()[-1:] == ['exit:0'], '.claude/settings.local.json is ignored by git')
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
