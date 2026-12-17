#!/usr/bin/env python3
"""Read-only check of the maintenance branches of a release line (ADR-0014, decision 5).

    python3 -I .tools/line-check.py LINE        (make line-check LINE=21)

For the branches devel-LINE, master-LINE and stable-LINE it reports two things and writes nothing:

1. the tooling: the branch must carry the same .tools/, Makefile, sx-helm, tests/security and permission rules as `devel`, and its
   .tools/config may differ only by the line variables. Local git only (read-only commands, no fetch): a branch that does not exist yet is ABSENT,
   which is the normal state before it is cut.
2. the protection that GitHub and GitLab APPLY to those names, read from the platforms (rulesets and protected branch patterns work before the
   branch exists): GitHub through `gh api` and GitLab through `glab api`, both with a GET and no field, no -X, no --method. The rule is that
   the protection is confirmed here BEFORE the first push of a maintenance branch.

Fail closed: when the protection cannot be read (no program, no credentials, 401, 403, 404, a network error, an answer of an unknown shape) the line
says NOT VERIFIED and the exit status is not 0; "PROTECTED" is printed only when the rules that apply were read and are the required ones.
Nothing secret is printed: no token, no header, no raw answer, only branch names, rule types and access levels.
Exit status: 0 everything verified, 1 a definite problem (NOT PROTECTED, DIFFERS, config mismatch), 3 nothing definite but something NOT VERIFIED, 2 usage.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse

LINE_RE = re.compile(r'[1-9][0-9]{1,3}')                  # fullmatch: 21, 22, 500, 600; never one digit, never a leading zero, never a line break                 # a MAJOR of ADR-0014: 21, 22, 500, 600 (never one digit, never a leading zero)
KINDS = ('devel', 'master', 'stable')
# what a release or a check runs: the tooling, the CI that releases and checks, the tests that guard them, the permission rules
TOOLING_PATHS = ['.tools', 'Makefile', 'sx-helm', '.gitlab-ci.yml', '.gitlab', '.github', '.gitattributes', 'docs/pgp_keys.asc', 'tests/release', 'tests/security',
                 '.claude/settings.json', ':(exclude).tools/repo-release', ':(exclude).tools/stable-keep.txt']   # the last two are state that differs per line by design
LINE_VARIABLES = {'WORK_BRANCH', 'MASTER_BRANCH', 'STABLE_BRANCH', 'STABLE_MAINRELEASE', 'STABLE_SUBRELEASE',
                  'HELM_REPO_ARCHIVE_RELEASES', 'HELM_REPO_LEGACY_RELEASES'}
CONFIG_LINE = re.compile(r'[+-]([A-Z_]+)="[A-Za-z0-9._ -]*"')      # a changed line of .tools/config that may differ: the whole line, nothing after the closing quote (the file is sourced by bash)
GITHUB_REQUIRED = {'devel': {'deletion', 'non_fast_forward'},
                   'master': {'deletion', 'non_fast_forward', 'update'},
                   'stable': {'deletion', 'non_fast_forward', 'update'}}
RESTRICTED_KINDS = {'master', 'stable'}            # GitLab access levels: 0 no one, 30 developers, 40 maintainers, 60 admin
TIMEOUT = 60

problems = []        # definite problems
unknowns = []        # things that could not be verified


def say(text):
    print(text, flush=True)


def git(*args):
    """Read-only git. No external diff program, no textconv, no pager: whatever the configuration of the repository says."""
    cmd = ['git', '-c', 'core.pager=cat', '-c', 'core.fsmonitor=false'] + list(args)
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT)
    return r.returncode, r.stdout


def config_value(text, name):
    m = re.search(r'^%s="?([^"\n]*)"?\s*$' % re.escape(name), text, re.M)
    return m.group(1) if m else None


def find_ref(branch):
    for ref in ('refs/heads/%s' % branch, 'refs/remotes/origin/%s' % branch):
        rc, out = git('rev-parse', '--verify', '--quiet', ref + '^{commit}')
        if rc == 0:
            return ref, out.strip()
    return None, None


def config_changes(diff):
    """The changed lines of .tools/config that are not exactly NAME="plain value" for a line variable. .tools/config is SOURCED by bash: a line that
    starts with a line variable but carries more (a command after the closing quote) is a difference, not a variable."""
    other = set()
    for l in diff.splitlines():
        if l[:1] not in '+-' or l.startswith(('+++', '---')):
            continue
        m = CONFIG_LINE.fullmatch(l)
        if m and m.group(1) in LINE_VARIABLES:
            continue
        other.add(l[:60])
    return sorted(other)


def config_twice(text):
    """The line variables that .tools/config defines more than once (the last definition wins when it is sourced, the first when it is read here)."""
    return sorted(n for n in LINE_VARIABLES if len(re.findall(r'^%s=' % n, text, re.M)) > 1)


def check_tooling(line):
    say('== tooling: the branches of line %s against devel (local git, nothing fetched)' % line)
    base_ref, base_sha = find_ref('devel')
    if not base_ref:
        say('  devel                 NOT VERIFIED (no local ref of devel)')
        unknowns.append('devel is missing')
        return
    rc, remote_sha = git('rev-parse', '--verify', '--quiet', 'refs/remotes/origin/devel^{commit}')
    if rc == 0 and remote_sha.strip() != base_sha:
        say('  base devel            local %s, origin/devel %s: NOT VERIFIED (the base of the comparison is not settled: push or fetch devel first)' % (base_sha[:12], remote_sha.strip()[:12]))
        unknowns.append('local devel differs from origin/devel')
        return
    say('  base devel            %s (local %s)' % (base_sha[:12], 'and origin/devel agree' if rc == 0 else 'devel only, no origin/devel to compare with'))
    configs = {}
    for kind in KINDS:
        name = '%s-%s' % (kind, line)
        ref, sha = find_ref(name)
        if not ref:
            states = {r: remote_head(r, name) for r in REMOTES}
            has = [r for r, v in states.items() if v == 'yes']
            blind = [r for r, v in states.items() if v == 'unreadable']
            if has:
                say('  %-21s EXISTS ON %s, ABSENT LOCALLY: NOT VERIFIED (fetch it, then run the check again)' % (name, ' and '.join(has)))
                unknowns.append('%s exists on %s but is not fetched' % (name, ' and '.join(has)))
            elif blind:
                say('  %-21s ABSENT LOCALLY, and %s cannot be read: NOT VERIFIED (a branch may exist there)' % (name, ' and '.join(blind)))
                unknowns.append('%s: %s cannot be read' % (name, ' and '.join(blind)))
            else:
                say('  %-21s ABSENT (not on this clone, not on %s)' % (name, ' or '.join(REMOTES)))
            continue
        rc, out = git('diff', '--no-ext-diff', '--no-textconv', '--name-status', base_sha, sha, '--', *TOOLING_PATHS)
        changed = [l.split('\t', 1)[1] for l in out.splitlines() if '\t' in l and l.split('\t', 1)[1] != '.tools/config']
        rc2, cfg_diff = git('diff', '--no-ext-diff', '--no-textconv', '-U0', base_sha, sha, '--', '.tools/config')
        outside = config_changes(cfg_diff)
        if rc != 0 or rc2 != 0:
            say('  %-21s NOT VERIFIED (git diff failed)' % name)
            unknowns.append('%s: git diff failed' % name)
            continue
        if changed or outside:
            say('  %-21s DIFFERS from devel' % name)
            for path in changed[:15]:
                say('      %s' % path)
            if outside:
                say('      .tools/config outside the line variables: %s' % ', '.join(outside[:10]))
            problems.append('%s: the tooling differs from devel' % name)
        else:
            say('  %-21s same tooling as devel (%s)' % (name, sha[:12]))
        rc3, text = git('show', '%s:.tools/config' % sha)
        configs[kind] = text if rc3 == 0 else ''
    if configs:
        want = {'WORK_BRANCH': 'devel-%s' % line, 'MASTER_BRANCH': 'master-%s' % line, 'STABLE_BRANCH': 'stable-%s' % line, 'STABLE_MAINRELEASE': line}
        for kind, text in configs.items():
            wrong = ['%s=%s' % (k, config_value(text, k)) for k, v in want.items() if config_value(text, k) != v]
            wrong += ['%s defined twice' % k for k in config_twice(text)]
            name = '%s-%s' % (kind, line)
            if wrong:
                say('  %-21s .tools/config names another line: %s' % (name, ', '.join(wrong)))
                problems.append('%s: .tools/config does not describe line %s' % (name, line))
            else:
                say('  %-21s .tools/config describes line %s' % (name, line))


REMOTES = ('origin', 'gitlab')


def remote_head(remote, branch):
    """'yes' when the remote has refs/heads/<branch>, 'no' when it has not, 'unreadable' when it cannot be asked (git ls-remote reads, it writes nothing)."""
    rc, out = git('ls-remote', '--heads', remote, 'refs/heads/%s' % branch)
    if rc != 0:
        return 'unreadable'
    return 'yes' if out.strip() else 'no'


def remote_url(name):
    rc, out = git('config', '--get', 'remote.%s.url' % name)
    return out.strip() if rc == 0 else ''


def program(name):
    """The program that PATH resolves, printed with its version: the PATH of the owner decides which gh and glab are trusted."""
    path = shutil.which(name)
    if path:
        try:
            r = subprocess.run([path, '--version'], capture_output=True, text=True, timeout=TIMEOUT)
            version = (r.stdout.strip().splitlines() or ['no version'])[0][:80]
        except (OSError, subprocess.TimeoutExpired):
            version = 'no version'
        say('  program %-5s %s (%s)' % (name, path, version))
    return path


def api(argv, host_env):
    """Run one API program; return (status, text): status is 'ok' or a short fixed reason. The raw answer is never printed."""
    env = dict(os.environ)
    env.update({'GH_PROMPT_DISABLED': '1', 'GH_NO_UPDATE_NOTIFIER': '1', 'NO_COLOR': '1', 'GLAB_CHECK_UPDATE': 'false', 'GLAB_SEND_TELEMETRY': 'false'})
    env.update(host_env)
    try:
        r = subprocess.run(argv, capture_output=True, text=True, timeout=TIMEOUT, env=env)
    except (OSError, subprocess.TimeoutExpired):
        return 'the program did not answer', ''
    if r.returncode != 0:
        m = re.search(r'HTTP (\d{3})', r.stderr + r.stdout)
        return ('HTTP %s' % m.group(1)) if m else 'the program failed (exit %d)' % r.returncode, ''
    return 'ok', r.stdout


ADMIN_BYPASS = {('RepositoryRole', 5), ('OrganizationAdmin', 1)}      # the actors of "the admin role only" (a ruleset: actor_type, actor_id)


def github_ruleset(owner, repo, rule, cache):
    """GET the ruleset that a rule comes from: its enforcement and its bypass actors. Returns (info, reason): info is None when it cannot be read."""
    rid = rule.get('ruleset_id')
    kind = rule.get('ruleset_source_type', 'Repository')
    source = rule.get('ruleset_source') or '%s/%s' % (owner, repo)
    if not isinstance(rid, int) or kind not in ('Repository', 'Organization') or not re.match(r'^[A-Za-z0-9._/-]+$', str(source)):
        return None, 'a rule without a readable ruleset'
    key = (kind, source, rid)
    if key not in cache:
        path = ('repos/%s/rulesets/%d' % (source, rid)) if kind == 'Repository' else ('orgs/%s/rulesets/%d' % (source, rid))
        status, text = api(['gh', 'api', '-H', 'Accept: application/vnd.github+json', path], {'GH_HOST': 'github.com'})
        info = None
        if status == 'ok':
            try:
                data = json.loads(text)
                enforcement = data['enforcement']
                assert isinstance(enforcement, str)
                actors = data.get('bypass_actors')
                if actors is not None:
                    assert isinstance(actors, list)
                    actors = sorted((str(a['actor_type']), a.get('actor_id')) for a in actors)
                info = {'enforcement': enforcement, 'bypass': actors}
            except (ValueError, KeyError, TypeError, AssertionError):
                status = 'the answer has an unknown shape'
        cache[key] = (info, status)
    info, status = cache[key]
    return info, status


def github_check(line):
    say('== protection on GitHub: the rulesets that apply to the names (read with GET, valid before the branch exists; classic branch protection is not read here: a branch protected only that way shows NOT PROTECTED)')
    url = remote_url('origin')
    m = re.match(r'^(?:git@github\.com:|https://github\.com/|ssh://git@github\.com/)([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+?)(?:\.git)?/?$', url)
    if not m:
        say('  NOT VERIFIED (the remote origin is not a github.com repository)')
        unknowns.append('github: the remote origin is not a github.com repository')
        return
    owner, repo = m.group(1), m.group(2)
    if not program('gh'):
        say('  NOT VERIFIED (gh is not installed)')
        unknowns.append('github: gh is not installed')
        return
    cache = {}
    for kind in KINDS:
        name = '%s-%s' % (kind, line)
        status, text = api(['gh', 'api', '-H', 'Accept: application/vnd.github+json', 'repos/%s/%s/rules/branches/%s?per_page=100' % (owner, repo, name)], {'GH_HOST': 'github.com'})
        if status != 'ok':
            say('  %-21s NOT VERIFIED (%s)' % (name, status))
            unknowns.append('github %s: %s' % (name, status))
            continue
        try:
            rules = json.loads(text)
            assert isinstance(rules, list) and all(isinstance(r['type'], str) for r in rules)
        except (ValueError, KeyError, TypeError, AssertionError):
            say('  %-21s NOT VERIFIED (the answer has an unknown shape)' % name)
            unknowns.append('github %s: unknown answer' % name)
            continue
        if len(rules) >= 100:
            say('  %-21s NOT VERIFIED (100 rules or more: only the first page is read)' % name)
            unknowns.append('github %s: more rules than one page' % name)
            continue
        # a rule counts when the ruleset it comes from is ENFORCED; the bypass actors of those rulesets say who can push anyway
        enforced, not_enforced, bypass, unreadable = set(), [], set(), None
        for rule in rules:
            info, why = github_ruleset(owner, repo, rule, cache)
            if info is None:
                unreadable = why
                break
            if info['enforcement'] == 'active':
                enforced.add(rule['type'])
                if info['bypass'] is None:
                    unreadable = 'the bypass actors of ruleset %s are not visible to this account' % rule.get('ruleset_id')
                    break
                bypass.update(info['bypass'])
            else:
                not_enforced.append('%s (%s)' % (rule['type'], info['enforcement']))
        if unreadable:
            say('  %-21s NOT VERIFIED (%s)' % (name, unreadable))
            unknowns.append('github %s: %s' % (name, unreadable))
            continue
        types = sorted(enforced)
        missing = sorted(GITHUB_REQUIRED[kind] - enforced)
        others = sorted({str(a[0]) for a in bypass if a not in ADMIN_BYPASS})
        facts = 'rules enforced: %s%s; bypass: %s' % (', '.join(types) or 'none', ('; not enforced: ' + ', '.join(sorted(not_enforced))) if not_enforced else '',
                                                    ('admin role only (the owner\'s decision: it can still push, force-push and delete)' if not others else ', '.join(others)) if bypass else 'nobody')
        if missing:
            say('  %-21s NOT PROTECTED: no enforced rule %s (%s)' % (name, ', '.join(missing), facts))
            problems.append('github %s is not protected (no enforced rule %s)' % (name, ', '.join(missing)))
        elif others:
            say('  %-21s NOT PROTECTED: the rules can be bypassed by more than the admin role (%s)' % (name, facts))
            problems.append('github %s: the rules can be bypassed by %s' % (name, ', '.join(others)))
        else:
            say('  %-21s PROTECTED (%s)' % (name, facts))


def gitlab_pattern(pattern):
    return re.compile('^' + '.*'.join(re.escape(p) for p in pattern.split('*')) + '$')


def gitlab_check(line):
    say('== protection on GitLab: the protected branch patterns that match the names (read with GET)')
    url = remote_url('gitlab')
    m = re.match(r'^(?:git@gitlab\.com:|https://gitlab\.com/|ssh://git@gitlab\.com/)([A-Za-z0-9._/-]+?)(?:\.git)?/?$', url)
    if not m:
        say('  NOT VERIFIED (the remote gitlab is not a gitlab.com repository)')
        unknowns.append('gitlab: the remote gitlab is not a gitlab.com repository')
        return
    project = urllib.parse.quote(m.group(1), safe='')
    if not program('glab'):
        say('  NOT VERIFIED (glab is not installed)')
        unknowns.append('gitlab: glab is not installed')
        return
    entries = []
    for page in range(1, 6):
        status, text = api(['glab', 'api', 'projects/%s/protected_branches?per_page=100&page=%d' % (project, page)], {'GITLAB_HOST': 'gitlab.com'})
        if status != 'ok':
            say('  NOT VERIFIED (%s)' % status)
            unknowns.append('gitlab: %s' % status)
            return
        try:
            chunk = json.loads(text)
            assert isinstance(chunk, list) and all(isinstance(e, dict) and isinstance(e.get('name'), str) for e in chunk)
        except (ValueError, AssertionError):
            say('  NOT VERIFIED (the answer has an unknown shape)')
            unknowns.append('gitlab: unknown answer')
            return
        if not chunk:
            break
        entries += chunk
    else:
        say('  NOT VERIFIED (more than 4 pages of protected branch patterns)')
        unknowns.append('gitlab: too many patterns')
        return
    allowed_levels = {0, 40, 60}          # no one, maintainers, administrators
    for kind in KINDS:
        name = '%s-%s' % (kind, line)
        matching = [e for e in entries if gitlab_pattern(e['name']).match(name)]
        if not matching:
            say('  %-21s NOT PROTECTED: no protected branch pattern matches it' % name)
            problems.append('gitlab %s is not protected' % name)
            continue
        bad, facts = [], []
        try:
            if any(e['allow_force_push'] is not False for e in matching):
                if any(e['allow_force_push'] is True for e in matching):
                    bad.append('a force push is allowed')
                else:
                    raise ValueError('allow_force_push is not a boolean')
            if kind in RESTRICTED_KINDS:
                for what in ('push_access_levels', 'merge_access_levels'):
                    entries_of = [l for e in matching for l in e[what]]
                    if not entries_of:
                        raise ValueError('no %s' % what)
                    levels = sorted({int(l['access_level']) for l in entries_of})
                    named = sorted({k for l in entries_of for k in ('user_id', 'group_id', 'deploy_key_id') if l.get(k)})
                    facts.append('%s %s' % (what.split('_')[0], levels))
                    if set(levels) - allowed_levels:
                        bad.append('level %s may %s' % (', '.join(str(v) for v in sorted(set(levels) - allowed_levels)), what.split('_')[0]))
                    if named:
                        bad.append('a %s may %s' % (' and '.join(n[:-3].replace('_', ' ') for n in named), what.split('_')[0]))
            # who can remove the protection is part of it: on master-N and stable-N an absent or empty list is NOT VERIFIED (some plans do not report it)
            unprotect_entries = [l for e in matching for l in (e.get('unprotect_access_levels') or [])]
            unprotect = sorted({int(l['access_level']) for l in unprotect_entries})
            facts.append('unprotect %s' % (unprotect if unprotect_entries else 'not reported'))
            if kind in RESTRICTED_KINDS and not unprotect_entries:
                raise ValueError('who may unprotect is not reported')
            if set(unprotect) - {40, 60}:
                bad.append('level %s may unprotect' % ', '.join(str(v) for v in sorted(set(unprotect) - {40, 60})))
            named_unprotect = sorted({k for l in unprotect_entries for k in ('user_id', 'group_id', 'deploy_key_id') if l.get(k)})
            if named_unprotect:
                bad.append('a %s may unprotect' % ' and '.join(n[:-3].replace('_', ' ') for n in named_unprotect))
        except (KeyError, TypeError, ValueError, AssertionError):
            say('  %-21s NOT VERIFIED (the answer has an unknown shape, or no push, merge or unprotect level)' % name)
            unknowns.append('gitlab %s: unknown answer' % name)
            continue
        patterns = ', '.join(sorted({re.sub(r'[^A-Za-z0-9*._/-]', '?', e['name'])[:40] for e in matching}))
        if bad:
            say('  %-21s NOT PROTECTED: %s (patterns %s)' % (name, '; '.join(bad), patterns))
            problems.append('gitlab %s is not protected (%s)' % (name, '; '.join(bad)))
        else:
            say('  %-21s PROTECTED (patterns %s, %s, no force push)' % (name, patterns, ', '.join(facts)))


def main(argv):
    if len(argv) != 2 or not LINE_RE.fullmatch(argv[1]):
        print('usage: line-check.py LINE (a chart MAJOR of ADR-0014 such as 21, 22 or 500)', file=sys.stderr)
        return 2
    line = argv[1]
    say('line-check LINE=%s (read-only)' % line)
    check_tooling(line)
    github_check(line)
    gitlab_check(line)
    say('')
    if problems:
        say('NOT OK: %d problem(s)' % len(problems))
        for p in problems:
            say('  - %s' % p)
    if unknowns:
        say('NOT VERIFIED: %d point(s) could not be read' % len(unknowns))
        for u in unknowns:
            say('  - %s' % u)
    if problems:
        return 1
    if unknowns:
        return 3
    say('OK: the tooling of the branches that exist is the one of devel, and both platforms protect the three names')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
