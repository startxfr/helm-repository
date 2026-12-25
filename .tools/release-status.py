#!/usr/bin/env python3
"""Read-only facts about the release state of the charts, and the plan of a batch released by dependency waves. Nothing is written, no network, no S3.

usage: release-status.py ROOT status [--group GROUP] [--version V] [--all]
       release-status.py ROOT plan --version V [--group GROUP|all] [--all]
       release-status.py ROOT versions (--version V | --highest H) [--all]
       release-status.py ROOT close-blockers --highest H [--all]
       release-status.py ROOT check-pins --chart NAME --version V [--all]
       release-status.py ROOT batch-file --version V [--all]
       release-status.py ROOT open-batch
       release-status.py ROOT version-used --chart NAME --version V     (prints `used` when a release commit of the chart set exactly V, reverted or not)
       release-status.py ROOT release-commit CHART VERSION     (prints the commit that set VERSION as a release commit of CHART, read as `make status` reads
                                                                    it; prints nothing when none did; exit 2 when several did: the reference is ambiguous)
       release-status.py ROOT head-subject-is CHART VERSION TEXT     (exit 0 when the subject of HEAD, read as the gates read it, is TEXT and HEAD is the release commit of CHART at VERSION: Chart.yaml of the commit has
                                                                    VERSION; 1 when it is not; 2 when it cannot be read)

Everything is read from COMMITTED data: the Chart.yaml of each chart at HEAD, .tools/repo-release at HEAD (unmodified and unstaged, else exit 2), the index of the main release at
HEAD (docs/repos/<STABLE_MAINRELEASE>/index.yaml, which must be unmodified and unstaged: it is the index as of the last make publish), the commits. The one exception is
check-pins, which reads the work tree Chart.yaml of ONE chart: the file that bump-pins has just written and that is not committed yet. Git runs without replace objects, optional locks, file system monitor,
external diff, textconv or signature display. A fact that cannot be read, a duplicate or empty key of .tools/config, a dependency cycle, an internal dependency that is
not a chart, a chart outside the four groups: exit 2, nothing is guessed. Exit codes: 0 ok (the lines are the answer), 2 bad input or an unreadable fact.

A chart has a group, from its name: core (project, operator, sxapi, suite, unifai), cluster (cluster-*), example (example-*), chaos (chaos, chaos-*).
"The last tag" is the highest exact tag MAJOR.MINOR.PATCH of the line of STABLE_MAINRELEASE, WHETHER OR NOT devel contains it (release tags sit on the merge commits of
stable); a pre-release tag or a tag of another line is ignored. The batch is the charts whose tree differs from that tag and that are not CLOSED (all charts with --all). A chart is closed when its last commit is its release commit and its version is
not above .tools/repo-release: a single-chart release closes itself, a batch is closed by make release-close, and neither is released again until the chart changes.
A chart is `pending` (the last commit that touched it is not a release commit that changed its Chart.yaml to the version it has), `released` (that release commit was made,
which does not say that the upload succeeded) or `published` (its version is in the committed index). A batch is OPEN while a chart of it has a release commit that carries the
committed file .tools/release-batch (the base V, the highest version and the computed set: chart, version, wave), written in the release commit of the first wave and removed by
make release-close in the commit that writes repo-release. Present means a batch is open, absent means none. Every run checks it against a fresh computation from committed data;
any difference exits 2 and names the cause. A release commit above .tools/repo-release while the file is absent is an inconsistency (exit 2) too. A failed single-chart release does not leave one: its release commit
has written .tools/repo-release to its own version. Also exit 2: a release commit at another version than its row, a row of a lower wave with no release commit while a higher
wave has one (a wave is never skipped), a row released and not published while a row of a higher wave is released (a wave starts once the waves below are published).
Normal: rows without a release commit in the lowest incomplete wave or above, any mix of released and not released rows inside the lowest incomplete wave.
A pending chart whose Chart.yaml version is at or above its computed version, or whose computed version the index already serves (a dependency removed, a chart changed after
its release, a version already used), makes the plan exit 2 and is named: it would be released again at an old version or at the same one.

THE BATCH BY WAVES. A pin is strictly below the version of the chart that carries it and resolves on the published index (ADR-0006). So each chart of the batch is released
one version above its highest dependency released in the same batch, and at V (the base of the batch) when it has none: its offset is 0 or 1 + the highest offset of its in-batch
dependencies, its version is V + offset (patch). A wave is the set of charts with the same offset. `plan` prints, for a base V and an optional group, what a run releases now
(the lowest wave that is not released yet, the charts of the group whose in-batch dependencies are published), what waits, and the state of the batch.
`close-blockers` accepts exactly the computed set: V is the highest version H minus the highest offset.
"""
import os
import re
import subprocess
import sys
import tempfile

import yaml

CORE = ('project', 'operator', 'sxapi', 'suite', 'unifai')
GROUPS = ('core', 'cluster', 'example', 'chaos')
NAME_RE = re.compile(r'[a-z0-9][a-z0-9-]*')
V3 = r'(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'    # no leading zero: 21.03.2 and 21.3.02 are not versions
VERSION_RE = re.compile(V3)
BRANCH_RE = re.compile(r'[A-Za-z0-9][A-Za-z0-9._/-]*')
MAX_CHART_YAML = 256 * 1024    # the Chart.yaml of a release commit is read by a pure Python parser: a larger one is refused (exit 2), not parsed
HEAD_BYTES = 64 * 1024         # of a commit object only this much is kept (its headers and the start of its message); the rest is read and thrown away in chunks
MAX_SUBJECT = 4096             # a subject is cut to this length, never dropped (the description of a release is at most 300 characters, the tool refuses a longer one; a dropped subject would hide a release)
# no replace refs (a replaced blob changes a verdict), no optional locks or index refresh, no file system monitor, no pager, no signature display, and the output encoding of the log fixed:
# i18n.logOutputEncoding (which defaults to i18n.commitEncoding) set to UTF-16 in the repository, the user or an included config re-encodes every subject, no release subject matches, and the
# walk is empty with exit status 0 (the gate would fail open). A -c of the command line wins over every config file. Also fixed: no commit-graph (a graph with zeroed changed-path filters empties the
# walk of one chart, and rewritten parents act like a graft), no log.follow, no column output (column.ui=always puts `git tag --list` on one line), and no graft advice.
GIT = ['git', '--no-replace-objects', '--no-optional-locks', '-c', 'core.fsmonitor=false', '-c', 'core.pager=cat', '-c', 'log.showSignature=false', '-c', 'i18n.logOutputEncoding=UTF-8',
       '-c', 'core.commitGraph=false', '-c', 'log.follow=false', '-c', 'column.ui=never', '-c', 'advice.graftFileDeprecated=false']


def fail(msg):
    print('release-status: ' + msg, file=sys.stderr)
    sys.exit(2)


def git_env():
    """The environment of git: none of the GIT_* variables of the caller (GIT_LITERAL_PATHSPECS=1 would make the walk of charts/*/Chart.yaml match nothing, with status 0; GIT_DIR, GIT_WORK_TREE,
    GIT_ALTERNATE_OBJECT_DIRECTORIES, GIT_CONFIG_* would change what is read), no graft file (a .git/info/grafts hides history, and --is-shallow-repository does not say so) and no lazy fetch (a
    missing object of a partial clone is an error here, never a download: this tool does not use the network)."""
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env['GIT_GRAFT_FILE'] = os.devnull
    env['GIT_NO_LAZY_FETCH'] = '1'
    return env


def git(root, *args, raw=False):
    try:
        r = subprocess.run(GIT + ['-C', root] + list(args), capture_output=True, env=git_env())
    except OSError as e:
        fail('git cannot be run: %s' % e)
    out = r.stdout if raw else r.stdout.decode('utf-8', 'replace').strip()
    return r.returncode, out


def subject_of(message):
    """The subject of a message as the gates read it, not git's own rule: the first paragraph (a blank line is a line of white space only, leading blank lines are skipped), its lines stripped and joined by
    a space, cut to MAX_SUBJECT characters. It only over-matches (two messages that git reads differently can give the same subject here), it never hides a release."""
    para = []
    for line in message.split('\n'):
        if not line.strip():
            if para:
                break
            continue
        para.append(line.strip())
    return ' '.join(para)[:MAX_SUBJECT]


def commit_subjects(root, shas):
    """{sha: subject} read from the commit objects themselves (git cat-file --batch), never from git log --format=%s: the log re-encodes a message from the `encoding` header of its commit to the
    output encoding, and a release commit made while i18n.commitEncoding was set (or forged with that header) carries a header that turns its ASCII subject into other characters, so that no
    release subject would match and the gate would fail open. The subject is the first paragraph of the message, its lines joined by a space, as git does. The `encoding` header is NOT used to
    decode: git writes the message of a commit as it was given (the tool writes UTF-8 or ASCII, whatever i18n.commitEncoding says), so the bytes of a release commit made by the tool are UTF-8
    whatever its header says; a header that is unknown or that fails to decode would otherwise make a real release commit unreadable or garbled. (A commit written by another tool in an encoding that
    changes ASCII without a NUL byte, EBCDIC, UTF-7 or Shift-JIS, is not read as a release: it is not one the tool made, and the read-back of every release commit, right after it is made,
    proves that the tool's own subject is read as written.) A blank line is a line of white space only, as in git.
    Only the candidate commits of the walk are read (the commits that touched a Chart.yaml), and only the first HEAD_BYTES of each are kept: the rest of a large object is read and thrown away in
    chunks, exactly as many bytes as git announces, so the stream stays in step and memory stays bounded. A subject longer than MAX_SUBJECT (or a first paragraph that does not end within
    HEAD_BYTES) is CUT, never dropped: a release whose description was long (the legacy entry point does not cap it) must still be read as a release, confirmed by its Chart.yaml like any other,
    and a forged long subject is then like a forged short one. Residual: a commit object whose HEADERS alone exceed HEAD_BYTES has no message in what is kept, its subject is '' (it needs a
    crafted object; nothing the tool writes). A commit that is missing or is not a commit, or a stream that ends early, is exit 2."""
    if not shas:
        return {}
    for sha in shas:
        if not re.fullmatch(r'[0-9a-f]{40}', sha):
            fail('git returned %r where a commit is expected' % sha[:50])
    out = {}
    with tempfile.TemporaryFile() as feed:
        feed.write(('\n'.join(shas) + '\n').encode())
        feed.seek(0)
        try:
            proc = subprocess.Popen(GIT + ['-C', root, 'cat-file', '--batch'], stdin=feed, stdout=subprocess.PIPE, env=git_env())
        except OSError as e:
            fail('git cannot be run: %s' % e)
        try:
            for sha in shas:
                head = proc.stdout.readline().rstrip(b'\n').split(b' ')
                if len(head) != 3 or head[0].decode('ascii', 'replace') != sha or head[1] != b'commit' or not head[2].isdigit():
                    fail('the commit %s cannot be read (missing from the object store, or not a commit)' % sha[:10])
                size = int(head[2])
                keep = proc.stdout.read(min(size, HEAD_BYTES))
                left = size - len(keep)
                if len(keep) != min(size, HEAD_BYTES):
                    fail('the commit %s is truncated' % sha[:10])
                while left > 0:
                    chunk = proc.stdout.read(min(left, 65536))
                    if not chunk:
                        fail('the commit %s is truncated' % sha[:10])
                    left -= len(chunk)
                if proc.stdout.read(1) != b'\n':
                    fail('the stream of git cat-file is out of step at the commit %s' % sha[:10])
                out[sha] = subject_of(keep.partition(b'\n\n')[2].decode('utf-8', 'replace'))
        finally:
            proc.stdout.close()
            proc.kill()
            proc.wait()
    return out


def history(root, pathspec):
    """[(sha, subject)] of the commits that touched the pathspec, merges included (--full-history), newest first."""
    rc, out = git(root, 'log', '--full-history', '--format=%H', 'HEAD', '--', pathspec)
    if rc != 0:
        fail('cannot read the history of %s' % pathspec[:80])
    shas = out.split()
    if not shas:
        # an empty walk of a path that exists at HEAD cannot be a real history (a commit-graph, an index or a git that does not say): never read as "nothing was released"
        if '*' in pathspec:
            rc, tree = git(root, 'ls-tree', '-r', '--name-only', 'HEAD', '--', 'charts/')
            if rc != 0:
                fail('cannot list the charts at HEAD to check the history of %s' % pathspec[:80])
            exists = any(re.fullmatch(r'charts/[^/]+/Chart\.yaml', x) for x in tree.splitlines())
        else:
            exists = tree_entry(root, 'HEAD', pathspec, pathspec[:80]) is not None
        if exists:
            fail('the history of %s is empty although the file exists at HEAD: the history cannot be read as it is' % pathspec[:80])
    subjects = commit_subjects(root, shas)
    return [(sha, subjects[sha]) for sha in shas]


def vtuple(v):
    return tuple(int(x) for x in v.split('.'))


def bump(v, n):
    """The patch of v, n above (n may be negative: the base of a batch from its highest version)."""
    a, b, c = vtuple(v)
    if c + n < 0:
        fail('%s has no version %d patches below it' % (v, -n))
    return '%d.%d.%d' % (a, b, c + n)


def group_of(name):
    if name in CORE:
        return 'core'
    if name.startswith('cluster-'):
        return 'cluster'
    if name.startswith('example-'):
        return 'example'
    if name == 'chaos' or name.startswith('chaos-'):
        return 'chaos'
    return ''


_CONFIG = {}


def config(root, key, required=True):
    """The value of KEY="value" of .tools/config: exactly one definition (bash would take the last one, a reader the first), quoted, and not empty when required."""
    if root not in _CONFIG:
        rc, blob = git(root, 'show', 'HEAD:.tools/config', raw=True)
        try:
            work = open(os.path.join(root, '.tools/config'), 'rb').read()
            if rc != 0 or blob != work:
                fail('.tools/config differs from HEAD (edited, staged or hidden from git): the gate reads the committed file, commit or restore it')
            _CONFIG[root] = blob.decode('utf-8')
        except (OSError, UnicodeDecodeError) as e:
            fail('cannot read .tools/config: %s' % str(e)[:80])
    lines = re.findall(r'^%s=(.*)$' % re.escape(key), _CONFIG[root], re.M)
    if len(lines) > 1:
        fail('%s is defined %d times in .tools/config' % (key, len(lines)))
    if not lines:
        if required:
            fail('%s is not defined in .tools/config' % key)
        return ''
    m = re.fullmatch(r'"([^"$`\\]*)"', lines[0])
    if not m:
        fail('%s is not a plain quoted value in .tools/config' % key)
    if required and not m.group(1):
        fail('%s is empty in .tools/config' % key)
    return m.group(1)


def main_release(root):
    main = config(root, 'STABLE_MAINRELEASE')
    if not re.fullmatch(r'[0-9]+', main):
        fail('STABLE_MAINRELEASE of .tools/config is not a number: %r' % main[:20])
    return main


def work_branch(root):
    wb = config(root, 'WORK_BRANCH')
    if not BRANCH_RE.fullmatch(wb):
        fail('WORK_BRANCH of .tools/config is not a branch name: %r' % wb[:30])
    return wb


def base_url(root):
    """The URL of the bucket, built from the validated config (never from the environment): an internal dependency is one whose repository is under it."""
    bucket, dc = config(root, 'HELM_REPO_AWSBUCKET'), config(root, 'HELM_REPO_AWSDC')
    if not re.fullmatch(r'[a-z0-9][a-z0-9.-]*', bucket) or not re.fullmatch(r'[a-z0-9-]+', dc):
        fail('HELM_REPO_AWSBUCKET or HELM_REPO_AWSDC of .tools/config is not well formed')
    return 'https://%s.s3.%s.amazonaws.com' % (bucket, dc)


def scalar(v, what):
    """str() of a string, a number or an empty value of a YAML document: a list or a mapping is refused (an anchored list expands without bound under str(): an alias bomb)."""
    if isinstance(v, bool) or not (v is None or isinstance(v, (str, int, float))):
        fail('%s is not a string or a number' % what)
    return str(v)


def tree_entry(root, commit, path, what):
    """(mode, type, object name) of ONE path of a commit, read from its tree (a blob that is missing from a partial clone does not matter here); None when the path is not in the commit.
    Absent is the only answer that reads as absent: a git that fails, or an answer that is not one entry for this path, is exit 2."""
    rc, out = git(root, '--literal-pathspecs', 'ls-tree', '-z', commit, '--', path, raw=True)
    if rc != 0:
        fail('cannot read %s' % what)
    entries = [e for e in out.decode('utf-8', 'replace').split('\0') if e]
    if not entries:
        return None
    m = re.fullmatch(r'([0-7]{6}) (blob|tree|commit) ([0-9a-f]{40}|[0-9a-f]{64})\t(.*)', entries[0], re.S) if len(entries) == 1 else None
    if not m or m.group(4) != path:
        fail('cannot read %s' % what)
    return m.group(1), m.group(2), m.group(3)


def chart_yaml_blob(root, spec, what):
    """The bytes of a Chart.yaml (spec: <commit or HEAD>:charts/<name>/Chart.yaml), read only when its tree entry is a regular file (mode 100644 or 100755: a gitlink, a tree or a symbolic link is not
    read, `git show` of a commit prints its diff whatever the size of the object says) and its size, asked first, is at most MAX_CHART_YAML (a pure Python parser reads it). The entry is read once and
    the size and the bytes are read from its object name: HEAD cannot move between the size and the read."""
    commit, _, path = spec.partition(':')
    entry = tree_entry(root, commit, path, what)
    if entry is None:
        fail('cannot read %s' % what)
    mode, kind, oid = entry
    if kind != 'blob' or mode not in ('100644', '100755'):
        fail('%s is not a file (it is a %s): it is not read, the release state cannot be read' % (what, 'symbolic link' if mode == '120000' else kind if kind != 'blob' else 'file of mode ' + mode))
    rc, size = git(root, 'cat-file', '-s', oid)
    if rc != 0 or not size.isdigit():
        fail('cannot read %s' % what)
    if int(size) > MAX_CHART_YAML:
        fail('%s is larger than %d bytes: it is not read, the release state cannot be read' % (what, MAX_CHART_YAML))
    rc, blob = git(root, 'cat-file', 'blob', oid, raw=True)
    if rc != 0:
        fail('cannot read %s' % what)
    return blob


def show(root, path):
    rc, out = git(root, 'show', 'HEAD:' + path, raw=True)
    if rc != 0:
        fail('cannot read %s at HEAD' % path)
    return out


_CHARTS = {}


def charts(root):
    """The charts at HEAD (directories of charts/ with a Chart.yaml), minus RETIRED_CHARTS."""
    if root not in _CHARTS:
        retired = set(config(root, 'RETIRED_CHARTS', required=False).split())
        rc, out = git(root, 'ls-tree', '-d', '--name-only', 'HEAD', 'charts/')
        if rc != 0:
            fail('cannot list the charts at HEAD')
        names = []
        for line in out.splitlines():
            d = line.split('/', 1)[1] if '/' in line else line
            if d.startswith('_') or d == 'docs' or d in retired:
                continue
            if tree_entry(root, 'HEAD', 'charts/%s/Chart.yaml' % d, 'charts/%s/Chart.yaml at HEAD' % d[:40]) is None:
                continue    # no Chart.yaml at HEAD: not a chart (the only answer that reads as absent)
            if not NAME_RE.fullmatch(d):
                fail('a chart directory has a name that is not a chart name: %r' % d[:40])
            names.append(d)
        _CHARTS[root] = sorted(names)
    return _CHARTS[root]


_CHART = {}


def chart_doc(root, name):
    if (root, name) not in _CHART:
        try:
            meta = yaml.safe_load(chart_yaml_blob(root, 'HEAD:charts/%s/Chart.yaml' % name, 'charts/%s/Chart.yaml at HEAD' % name).decode('utf-8'))
            version = scalar(meta['version'], 'the version of %s' % name)
            if not isinstance(meta.get('dependencies') or [], list):
                fail('the dependencies of %s are not a list' % name)
        except (yaml.YAMLError, KeyError, TypeError, UnicodeDecodeError, RecursionError, AttributeError) as e:
            fail('cannot read the version of %s: %s' % (name, str(e)[:80]))
        if not VERSION_RE.fullmatch(version):
            fail('the version of %s is not X.Y.Z: %r' % (name, version[:40]))
        _CHART[(root, name)] = (version, meta)
    return _CHART[(root, name)]


def chart_version(root, name):
    return chart_doc(root, name)[0]


def internal_dependencies(root, name, meta=None):
    """[(dependency name, pin)] of the internal dependencies of a chart: its repository is under the bucket URL. META is the parsed Chart.yaml (the one of HEAD by default)."""
    base = base_url(root)
    out = []
    meta = chart_doc(root, name)[1] if meta is None else meta
    deps = meta.get('dependencies') or []
    if not isinstance(deps, list):
        fail('the dependencies of %s are not a list' % name)
    for d in deps:
        if not isinstance(d, dict):
            fail('a dependency of %s is not a mapping' % name)
        if scalar(d.get('repository', ''), 'a repository of %s' % name).rstrip('/').startswith(base + '/'):
            dep = scalar(d.get('name'), 'a dependency name of %s' % name)
            if not NAME_RE.fullmatch(dep):
                fail('%s has an internal dependency that is not a chart name: %r' % (name, dep[:40]))
            out.append((dep, scalar(d.get('version'), 'a dependency version of %s' % name)))
    return out


_PUBLISHED = {}


def published(root, major=None):
    """{chart: {versions}} of the COMMITTED index of a line (the main release by default: the blob of HEAD), which must be unmodified in the work tree AND in the index of git."""
    major = str(int(major)) if major is not None else main_release(root)
    if (root, major) in _PUBLISHED:
        return _PUBLISHED[(root, major)]
    path = 'docs/repos/%s/index.yaml' % major
    if git(root, 'cat-file', '-e', 'HEAD:' + path)[0] != 0 and not os.path.lexists(os.path.join(root, path)) and git(root, 'diff', '--cached', '--quiet', '--', path)[0] == 0:
        _PUBLISHED[(root, major)] = {}    # no index at HEAD, none in the work tree, none staged: nothing is published yet (a new line)
        return _PUBLISHED[(root, major)]
    if git(root, 'diff', '--quiet', '--no-ext-diff', '--no-textconv', 'HEAD', '--', path)[0] != 0 or git(root, 'diff', '--cached', '--quiet', '--no-ext-diff', '--no-textconv', '--', path)[0] != 0:
        fail('%s differs from HEAD (in the work tree or staged): commit or restore it, the gate reads the committed index (as of the last make publish)' % path)
    blob = show(root, path)
    loader = getattr(yaml, 'CSafeLoader', yaml.SafeLoader)   # the index is 9 MB: the C parser takes a second, the Python one half a minute
    try:
        entries = (yaml.load(blob, Loader=loader) or {}).get('entries') or {}
        _PUBLISHED[(root, major)] = {c: {scalar(v.get('version'), 'a version of %s in the index' % str(c)[:40]) for v in (vs or [])} for c, vs in entries.items()}
    except (yaml.YAMLError, AttributeError, TypeError, RecursionError) as e:
        fail('cannot read the committed index %s: %s' % (path, str(e)[:80]))
    return _PUBLISHED[(root, major)]


def last_tag(root):
    main = main_release(root)
    rc, out = git(root, 'tag', '--list', main + '.*')
    if rc != 0:
        fail('cannot list the tags')
    tags = [t for t in out.splitlines() if re.fullmatch(re.escape(main) + r'\.[0-9]+\.[0-9]+', t)]
    return max(tags, key=vtuple) if tags else ''


def read_repo_release(root):
    """.tools/repo-release as committed at HEAD: modified in the work tree or staged is refused (the gate reads what was committed, as for the index)."""
    path = '.tools/repo-release'
    if git(root, 'diff', '--quiet', '--no-ext-diff', '--no-textconv', 'HEAD', '--', path)[0] != 0 or git(root, 'diff', '--cached', '--quiet', '--no-ext-diff', '--no-textconv', '--', path)[0] != 0:
        fail('%s differs from HEAD (in the work tree or staged): commit or restore it' % path)
    try:
        value = show(root, path).decode('utf-8').strip()
    except UnicodeDecodeError as e:
        fail('cannot read .tools/repo-release: %s' % str(e)[:80])
    if not VERSION_RE.fullmatch(value):
        fail('.tools/repo-release does not hold a version X.Y.Z: %r' % value[:40])
    return value


def changed_since(root, tag, name):
    if not tag:
        return True
    rc, _ = git(root, 'diff', '--quiet', '--no-ext-diff', '--no-textconv', tag, 'HEAD', '--', 'charts/' + name)
    if rc not in (0, 1):
        fail('cannot compare charts/%s with the tag %s' % (name, tag))
    return rc != 0


def release_commit_version(root, name, sha):
    """The version that the commit sha set as a release commit of the chart: its subject is `[chart/<name>] x -> y : ...`, it changed Chart.yaml and Chart.yaml has y in it; '' otherwise."""
    if not re.fullmatch(r'[0-9a-f]{40}', sha):
        return ''
    subject = commit_subjects(root, [sha])[sha]
    m = re.match(r'^\[chart/%s\] \S+ (?:→|->) (\S+) :' % re.escape(name), subject)
    if not m:
        return ''
    rc, names = git(root, 'diff-tree', '--root', '--no-commit-id', '--name-only', '-r', '--no-ext-diff', sha)
    if rc != 0:
        fail('cannot list the files of the commit %s of %s' % (sha[:10], name))
    if 'charts/%s/Chart.yaml' % name not in names.splitlines():
        return ''
    blob = chart_yaml_blob(root, '%s:charts/%s/Chart.yaml' % (sha, name), 'charts/%s/Chart.yaml of the release commit %s of %s' % (name, sha[:10], name))
    try:
        doc = yaml.safe_load(blob.decode('utf-8'))
    except (yaml.YAMLError, UnicodeDecodeError, RecursionError) as e:
        fail('the release commit %s of %s changed charts/%s/Chart.yaml to a file that does not parse (%s): it is not skipped, the release state cannot be read' % (sha[:10], name, name, type(e).__name__))
    # a mapping with a version that is a string or a number: str() of an anchored list or mapping can expand without bound (an alias bomb), and no version is one
    if not isinstance(doc, dict) or not isinstance(doc.get('version'), (str, int, float)) or isinstance(doc.get('version'), bool):
        return ''
    return m.group(1) if str(doc['version']) == m.group(1) else ''


def release_version(root, name, chart_yaml_only=False):
    """The version of the release commit of a chart: the last commit that touched it is `[chart/<name>] x -> y : ...`, it changed Chart.yaml and Chart.yaml has y in it.
    With chart_yaml_only the last commit that touched Chart.yaml is looked at instead: a later commit on the README or a template does not hide that the version was set by a release."""
    rc, sha = git(root, 'log', '-1', '--format=%H', 'HEAD', '--', 'charts/%s/Chart.yaml' % name if chart_yaml_only else 'charts/' + name)
    if rc != 0:
        fail('cannot read the history of charts/%s' % name)
    return release_commit_version(root, name, sha)


def require_full_history(root):
    """A shallow clone cannot tell which release commits exist (the one beyond the boundary is missing): refused."""
    rc, out = git(root, 'rev-parse', '--is-shallow-repository')
    if rc != 0 or out != 'false':
        fail('the repository is a shallow clone, or git cannot say so: the release commits beyond its boundary are not seen (git fetch --unshallow)')


RELEASE_SUBJECT = re.compile(r'^\[chart/([a-z0-9-]+)\] \S+ (?:→|->) (%s) :' % V3)
_RELEASES = {}


def release_rows(commits):
    """{chart: [(version tuple, version, sha)]} highest first, of the (sha, subject) pairs whose subject is a release subject."""
    found = {}
    for sha, subject in commits:
        m = RELEASE_SUBJECT.match(subject)
        if m:
            found.setdefault(m.group(1), []).append((vtuple(m.group(2)), m.group(2), sha))
    for rows in found.values():
        rows.sort(reverse=True)
    return found


def release_commits(root):
    """{chart: [(version tuple, version, sha)]} highest first, of the commits whose subject is a release subject, from ONE walk of the history of every Chart.yaml with the merges
    (--full-history: the default simplification keeps only the side of a merge that equals its result and hides the release commit of the other). The pathspec is read by git, so no
    attribute changes it. A subject is only a candidate: highest_release confirms the Chart.yaml of the commit."""
    if root in _RELEASES:
        return _RELEASES[root]
    require_full_history(root)
    found = release_rows(history(root, 'charts/*/Chart.yaml'))
    _RELEASES[root] = found
    return found


def release_commit_at(root, name, version):
    """The commit that set `version` as a release commit of the chart (its subject, and its Chart.yaml, as the gates read them), read from the
    same full-history walk as make status; '' when none did. Two commits that both set the version are refused: which one is the release is not
    known, so no content reference is guessed."""
    found = [sha for vt, v, sha in release_commits(root).get(name, [])
             if v == version and release_commit_version(root, name, sha) == version]
    if len(found) > 1:
        fail('%s: several release commits set %s (%s): the release commit is not known' % (name, version, ', '.join(s[:10] for s in found)))
    return found[0] if found else ''


def highest_release(root, name, ceiling=None):
    """The highest version that a release commit set for the chart, anywhere in the history: '' when none did. What Chart.yaml says now does not matter. With a ceiling (a version tuple)
    the versions above it are not looked at: a release above .tools/repo-release is a row of the open batch or an anomaly (a typo, a forged subject, a release that was reverted), and it must
    not hide the failed release below it."""
    for vt, version, sha in release_commits(root).get(name, []):
        if ceiling is not None and vt > ceiling:
            continue
        if release_commit_version(root, name, sha) == version:
            return version
    return ''


def version_used(root, version, name=None):
    """True when a release commit of the chart (of any chart when name is None), confirmed as highest_release confirms it, set EXACTLY this version, wherever that commit sits in the history and
    whether or not it was reverted: a revert leaves the release commit in the history, and a version of a release, failed or not, is never set again. The exact version only, never "above it"."""
    if root in _RELEASES or name is None:
        found = release_commits(root)
    else:
        require_full_history(root)
        found = release_rows(history(root, 'charts/%s/Chart.yaml' % name))
    for n in ([name] if name else sorted(found)):
        for _, v, sha in found.get(n, []):
            if v == version and release_commit_version(root, n, sha) == v:
                return True
    return False


BATCH_FILE = '.tools/release-batch'
ABANDON = ('the owner abandons the batch: ONE commit on devel, alone, that removes .tools/release-batch and sets .tools/repo-release to the highest version that is RELEASED '
           '(CLAUDE.md, Abandoning a batch): a chart released and not published is then listed by make status, and the owner publishes it (make publish, when only the index lacks it) or releases it again (a half published '
           'one: see the report of the failed upload) before the next batch and before any tag; the charts not released yet go to the next batch')
BATCH_HEAD = '# a batch released by waves is open: written by the first wave, removed by make release-close (never edit it by hand)'


def batch_text(base, rows, scope):
    """The text of the batch file: rows = [(chart, version, wave)], base = V, scope = changed (the charts changed since the last tag) or all (RELEASE_ALL)."""
    top = max(w for _, _, w in rows) if rows else 0
    out = [BATCH_HEAD, 'base %s' % base, 'highest %s' % bump(base, top), 'scope %s' % scope]
    out += ['%s %s %d' % (n, v, w) for n, v, w in sorted(rows)]
    return '\n'.join(out) + '\n'


def read_batch(root):
    """None when the file is absent at HEAD; else (base, highest, {chart: (version, wave)}, scope). Modified or staged: exit 2. Anything else than the exact format: exit 2."""
    if tree_entry(root, 'HEAD', BATCH_FILE, BATCH_FILE + ' at HEAD') is None:
        if os.path.lexists(os.path.join(root, BATCH_FILE)) or git(root, 'diff', '--cached', '--quiet', '--', BATCH_FILE)[0] != 0:
            fail('%s exists in the work tree or the index but not at HEAD: commit or remove it, the gate reads what is committed' % BATCH_FILE)
        return None
    if git(root, 'diff', '--quiet', '--no-ext-diff', '--no-textconv', 'HEAD', '--', BATCH_FILE)[0] != 0 or git(root, 'diff', '--cached', '--quiet', '--no-ext-diff', '--no-textconv', '--', BATCH_FILE)[0] != 0:
        fail('%s differs from HEAD (in the work tree or staged): commit or restore it' % BATCH_FILE)
    try:
        lines = show(root, BATCH_FILE).decode('utf-8').split('\n')
    except UnicodeDecodeError:
        fail('%s is not UTF-8' % BATCH_FILE)
    if len(lines) < 5 or lines[0] != BATCH_HEAD or lines[-1] != '':
        fail('%s is not in the expected format (first line, rows, final newline)' % BATCH_FILE)
    m1, m2 = re.fullmatch(r'base ([0-9]+\.[0-9]+\.[0-9]+)', lines[1]), re.fullmatch(r'highest ([0-9]+\.[0-9]+\.[0-9]+)', lines[2])
    m3 = re.fullmatch(r'scope (changed|all)', lines[3])
    if not m1 or not m2 or not m3:
        fail('%s has no valid base, highest and scope lines' % BATCH_FILE)
    rows = {}
    for line in lines[4:-1]:
        m = re.fullmatch(r'([a-z0-9][a-z0-9-]*) ([0-9]+\.[0-9]+\.[0-9]+) ([0-9]+)', line)
        if not m or m.group(1) in rows:
            fail('%s has a row that is not "chart version wave" or a chart twice: %r' % (BATCH_FILE, line[:60]))
        rows[m.group(1)] = (m.group(2), int(m.group(3)))
    return m1.group(1), m2.group(1), rows, m3.group(1)


def batch_state(root, tag, repo_release):
    """The open batch of the committed data: None (no batch, and nothing released above .tools/repo-release but failed single-chart releases) or (base, highest, rows, released),
    after the checks that make every release path fail closed (exit 2) on an inconsistency. released = [(chart, version)] of the charts of the file whose release commit exists."""
    b = read_batch(root)
    everything = bool(b) and b[3] == 'all'
    names = [n for n in charts(root) if everything or (changed_since(root, tag, n) and not closed(root, n, repo_release))]
    # a VERSION rule, whatever the last commit of the chart is (a docs commit must not hide an orphan release): a committed Chart.yaml version above repo-release is a release that no
    # file explains, or a hand edit of the version
    above = [n for n in names if vtuple(chart_version(root, n)) > vtuple(repo_release)]
    if b is None:
        if above:
            fail('Chart.yaml version(s) above .tools/repo-release (%s) and no %s: a batch that was released without its state (or a plain run that stopped half way). '
                 'If a version was edited by hand (no release commit), revert that commit; a revert of a RELEASE commit leaves it in the history and does not make its version free, and a half published version would then be listed by nothing: a release commit is never reverted, the chart is released again at a new version. Otherwise the owner commits .tools/repo-release at the highest version that is released (CLAUDE.md, Abandoning a batch), then publishes what is not published yet (or releases it again); nothing releases meanwhile' %
                 (', '.join('%s %s' % (n, chart_version(root, n)) for n in above[:6]), BATCH_FILE))
        return None
    for n in names:
        if not group_of(n):
            fail('%s belongs to none of the four groups (core, cluster, example, chaos): a batch needs a group for every chart' % n)
    base, highest, rows, scope = b
    if vtuple(base) <= vtuple(repo_release):
        fail('%s: the base %s is not above .tools/repo-release (%s)' % (BATCH_FILE, base, repo_release))
    off, _ = offsets(root, names)
    fresh = {n: (bump(base, off[n]), off[n]) for n in names}
    if fresh != rows:
        diff = sorted(set(fresh) ^ set(rows)) or sorted(n for n in rows if rows[n] != fresh[n])
        fail('%s does not match the computation from the committed data (%s): the set of the batch changed since its first wave (a chart or a dependency added, removed or changed '
             'in its dependencies) or the file was edited. The batch is not touched: see make status, ask the owner' % (BATCH_FILE, ', '.join(diff[:8])))
    top = max(off.values()) if off else 0
    if highest != bump(base, top):
        fail('%s: highest %s is not the base %s plus its highest wave (%s)' % (BATCH_FILE, highest, base, bump(base, top)))
    released = []
    for n in sorted(names):
        v = chart_version(root, n)
        if release_version(root, n) == v:
            if v != rows[n][0] and vtuple(v) > vtuple(repo_release):
                fail('%s was released at %s, the batch file says %s: a chart released at another version than its row; the batch is not touched, ask the owner' % (n, v, rows[n][0]))
            if vtuple(v) > vtuple(repo_release):
                released.append((n, v))
    done = {n for n, _ in released}
    top_done = max([rows[n][1] for n in done] + [-1])
    # a wave is never skipped: a row of a lower wave without its release commit while a row of a higher wave has one
    for n in sorted(rows):
        if n not in done and rows[n][1] < top_done:
            fail('%s (wave %d) has no release commit while a chart of the wave %d is released: a wave is never skipped; the batch is not touched, ask the owner' % (n, rows[n][1], top_done))
    # a wave starts only once the waves below it are published
    if top_done > 0:
        index = published(root)
        for n in sorted(done):
            if rows[n][1] < top_done and rows[n][0] not in index.get(n, set()):
                fail('%s (wave %d) is released and not published while a chart of the wave %d is released: a wave starts only once the waves below it are published; '
                     'publish (make publish) and go on, or ask the owner' % (n, rows[n][1], top_done))
    return base, highest, rows, released, scope


def closed(root, name, repo_release):
    """A chart whose last commit is its release commit, whose version is not above .tools/repo-release and which the committed index serves is released and closed: it is in no
    batch until it changes. A release commit that the index does not serve (a package or an upload that failed after a single-chart release wrote repo-release) is NOT closed."""
    v = chart_version(root, name)
    return release_version(root, name) == v and vtuple(v) <= vtuple(repo_release) and v in published(root).get(name, set())


def state(root, name, index):
    v = chart_version(root, name)
    if release_version(root, name) != v:
        return 'pending'
    return 'published' if v in index.get(name, set()) else 'released'


def members(root, tag, everything):
    repo_release = read_repo_release(root)
    names = [n for n in charts(root) if everything or (changed_since(root, tag, n) and not closed(root, n, repo_release))]
    for n in names:
        if not group_of(n):
            fail('%s belongs to none of the four groups (core, cluster, example, chaos): a batch needs a group for every chart' % n)
    return names


def offsets(root, names):
    """{chart: offset} for the charts of a batch: 0 without in-batch dependency, else 1 + the highest offset of its in-batch dependencies."""
    inb = set(names)
    deps = {}
    for n in names:
        deps[n] = []
        for dep, _ in internal_dependencies(root, n):
            if dep not in charts(root) and dep not in _retired(root):
                fail('%s depends on %s, which is not a chart of this repository' % (n, dep))
            if dep in inb:
                deps[n].append(dep)
    off, visiting = {}, set()

    def visit(n):
        if n in off:
            return off[n]
        if n in visiting:
            fail('dependency cycle through %s' % n)
        visiting.add(n)
        off[n] = max([-1] + [visit(d) for d in deps[n]]) + 1
        visiting.discard(n)
        return off[n]

    for n in sorted(names):
        visit(n)
    return off, deps


def _retired(root):
    return set(config(root, 'RETIRED_CHARTS', required=False).split())


def versions_of(base, off):
    return {n: bump(base, o) for n, o in off.items()}


def conflicts(root, names, ver, index):
    """Lines for the charts of the batch that cannot be released at their computed version: a chart that is not released yet and whose Chart.yaml version is at or above
    the computed one (a dependency removed since the first wave, a chart changed after its release, a version taken by hand), or whose computed version the index already
    serves (the index would then serve the old content as the latest)."""
    out = []
    for n in names:
        cv = chart_version(root, n)
        if state(root, n, index) != 'pending' and cv == ver[n]:
            continue    # released at its computed version
        if vtuple(cv) >= vtuple(ver[n]):
            out.append('version-not-below %s has %s, the computed version is %s: the set of the batch changed since its first wave, or the chart changed after its release; '
                       'check make status. %s' % (n, cv, ver[n], ABANDON))
        elif ver[n] in index.get(n, set()):
            out.append('version-already-published %s: the index already serves %s, the computed version: a published version is never released again. %s' % (n, ver[n], ABANDON))
        elif version_used(root, ver[n], n):
            out.append('version-already-released %s: a release commit of the chart set %s, the computed version (a failed release, or one that was reverted: a revert leaves the commit in the history): a version of a release is never used again, '
                       'start the batch from another base' % (n, ver[n]))
    return out


def cmd_plan(root, base, group, everything):
    tag = last_tag(root)
    index = published(root)
    repo_release = read_repo_release(root)
    if vtuple(base) <= vtuple(repo_release):
        fail('the base %s is not above .tools/repo-release (%s)' % (base, repo_release))
    bs = batch_state(root, tag, repo_release)
    if not bs:
        un = unpublished(root)
        if un:
            fail('released and not published: %s. Publish them first (make publish), or release them again: a batch opened now would take them in and the publish would take them out of the computed set' %
                 ', '.join('%s %s' % (n, v) for n, v in un[:8]))
    if bs and bs[0] != base:
        fail('a batch is open with the base %s (%s): run with VERSION=%s, or close it first' % (bs[0], BATCH_FILE, bs[0]))
    if bs and everything != (bs[4] == 'all'):
        fail('the open batch has the scope "%s" (%s): run it the same way (RELEASE_ALL=true for "all")' % (bs[4], BATCH_FILE))
    names = members(root, tag, everything)
    off, deps = offsets(root, names)
    ver = versions_of(base, off)
    top = max(off.values()) if off else 0
    todo_all, done = [], []
    for n in names:
        st = state(root, n, index)
        rel = chart_version(root, n) if st != 'pending' else ''
        if st == 'pending':
            todo_all.append(n)
        elif rel != ver[n]:
            todo_all.append(n)    # released before this batch (a single-chart release, a failed one, an earlier batch): the batch takes it again
        else:
            done.append(n)
    bad = conflicts(root, names, ver, index)
    if bad:
        fail('%d chart(s) cannot be released at their computed version:\n  %s' % (len(bad), '\n  '.join(bad[:12])))
    print('base: %s' % base)
    print('highest: %s' % bump(base, top))
    print('versions: %s' % ' '.join(bump(base, k) for k in range(top + 1)))
    in_scope = lambda n: not group or group == 'all' or group_of(n) == group
    todo = [n for n in todo_all if in_scope(n)]
    print('batch: %d chart(s), %d released, %d to release' % (len(names), len(done), len(todo_all)))
    unpub = sorted(n for n in done if state(root, n, index) != 'published')
    # a chart released (commit made) and not published: the cli re-packages it when its package is not in the mirror (a failed package or upload)
    for n in unpub:
        if in_scope(n):
            print('retry: %s %s' % (n, ver[n]))
    # the wave is the lowest INCOMPLETE wave of the whole batch: a group never goes above a wave that another group has not released (the batch would be wedged)
    open_all = todo_all + [n for n in unpub if n not in todo_all]
    low = min(off[n] for n in open_all) if open_all else 0
    wave = [n for n in todo if off[n] == low] if open_all else []
    if wave:
        ok = lambda d: state(root, d, index) == 'published' and chart_version(root, d) == ver[d]
        ready = [n for n in wave if all(ok(d) for d in deps[n])]
        print('wave: %d (version %s), %d chart(s), %d ready' % (low, bump(base, low), len(wave), len(ready)))
        for n in sorted(wave):
            if n in ready:
                print('release: %s %s' % (n, ver[n]))
            else:
                print('wait: %s %s for %s' % (n, ver[n], ','.join(sorted(d for d in deps[n] if not ok(d)))))
        later = sorted(n for n in todo if off[n] > low)
        if later:
            print('later: %d chart(s) in the next wave(s)' % len(later))
        print('state: %s' % ('release' if ready else 'publish'))
    elif todo_all and [n for n in unpub if off[n] == low]:
        # the lowest wave holds charts that are released and not published: nothing above it is released until the index serves them
        ok = lambda d: state(root, d, index) == 'published' and chart_version(root, d) == ver[d]
        if todo:
            nxt = min(off[n] for n in todo)
            for n in sorted(x for x in todo if off[x] == nxt):
                print('wait: %s %s for %s' % (n, ver[n], ','.join(sorted(d for d in deps[n] if not ok(d)))))
        for n in unpub:
            print('unpublished: %s %s' % (n, ver[n]))
        print('hint: make publish when the packages of these charts are in the mirror; the same GROUP= command again (GROUP=all or the group of the chart) packages again the charts whose package is not')
        print('state: publish')
    elif todo_all:
        if todo:
            print('other: the lowest wave (%d, version %s) holds charts of other groups (%s): they are released first, this group goes on after them' % (
                low, bump(base, low), ' '.join(sorted({group_of(n) for n in todo_all if off[n] == low}))))
        else:
            print('other: %d chart(s) of other groups are not released yet (%s)' % (len(todo_all), ' '.join(sorted(group_of(n) for n in set(todo_all)))))
        for n in unpub:
            print('unpublished: %s %s' % (n, ver[n]))
        print('state: other')
    else:
        for n in unpub:
            print('unpublished: %s %s' % (n, ver[n]))
        print('state: %s' % ('publish' if unpub else 'complete'))


def cmd_versions(root, base, highest, everything):
    scope_matches(root, last_tag(root), everything)
    tag = last_tag(root)
    names = members(root, tag, everything)
    off, _ = offsets(root, names)
    top = max(off.values()) if off else 0
    if highest:
        base = bump(highest, -top)
    print(' '.join(bump(base, k) for k in range(top + 1)))


def scope_matches(root, tag, everything):
    """An open batch has the scope of its file (changed|all): a close or a plan that computes the set with the other scope would accept another set."""
    bs = batch_state(root, tag, read_repo_release(root))
    if bs and everything != (bs[4] == 'all'):
        fail('the open batch has the scope "%s" (%s): run it the same way (RELEASE_ALL=true for "all")' % (bs[4], BATCH_FILE))


def cmd_close_blockers(root, highest, everything):
    index = published(root)
    tag = last_tag(root)
    scope_matches(root, tag, everything)
    names = members(root, tag, everything)
    off, deps = offsets(root, names)
    top = max(off.values()) if off else 0
    base = bump(highest, -top)
    ver = versions_of(base, off)
    out = []
    bs = batch_state(root, tag, read_repo_release(root))
    if not bs:
        out.append('no-open-batch there is no %s: nothing was released by waves' % BATCH_FILE)
    elif bs[1] != highest:
        out.append('wrong-highest the open batch has the highest version %s, not %s' % (bs[1], highest))
    if not names:
        out.append('no-chart-in-batch')
    out.extend(conflicts(root, names, ver, index))
    for n in names:
        st = state(root, n, index)
        if st != 'published':
            out.append('%s %s' % (st, n))
        elif chart_version(root, n) != ver[n]:
            out.append('version-mismatch %s (has %s, the computed version is %s)' % (n, chart_version(root, n), ver[n]))
    for n in names:
        for dep, pin in internal_dependencies(root, n):
            if dep in deps[n] and pin != ver[dep]:
                out.append('pin-not-in-batch %s pins %s %s, the version released in this batch is %s' % (n, dep, pin if VERSION_RE.fullmatch(pin) else repr(pin[:20]), ver[dep]))
    for line in out:
        print(line)


def unpublished(root):
    """[(chart, version)] of the changed charts whose HIGHEST release AT OR BELOW .tools/repo-release (the highest version that a release commit set for it, in the whole history, merges
    included, among the versions that are not above .tools/repo-release) is not served by the committed index of its own line: a release whose package or upload failed after its release
    commit, whatever Chart.yaml says now. A release commit above .tools/repo-release is a row of the open batch (batch_state reads it) or an anomaly, and it does not hide the failed release
    below it. A docs commit, a hand edit, a revert and a reapply, an attribute, a merge do not hide it. Such a version is never tagged. Releasing the chart again at a new version ends it once
    that version is published. Limits: only the charts changed since the last tag are examined; a release made without the subject that the tool writes (`[chart/<name>] x -> y : ...`) and a
    chart that was renamed are not seen; a revert of the release commit itself does not remove it from the history, and the version is not used again (version_used); that revert also reverts
    .tools/repo-release (a release commit wrote it), so the release is then above it and nothing is listed: the listing stays only when the revert leaves .tools/repo-release alone.
    A release commit is never reverted (CLAUDE.md, Repository version); a shallow clone is refused (exit 2)."""
    repo_release = read_repo_release(root)
    out = []
    tag = last_tag(root)
    # no group is needed to say that a version is not served: the charts changed since the last tag, closed or not
    for n in [c for c in charts(root) if changed_since(root, tag, c)]:
        best = highest_release(root, n, vtuple(repo_release))
        if not best:
            continue
        # the index of the line OF THE VERSION (an unpublished chart of the line before a new line stays listed)
        if best in published(root, vtuple(best)[0]).get(n, set()):
            continue
        out.append((n, best))
    return out


def cmd_unpublished(root):
    for n, v in unpublished(root):
        print('%s %s' % (n, v))


def cmd_open_batch(root):
    bs = batch_state(root, last_tag(root), read_repo_release(root))
    if bs:
        for n, v in bs[3]:
            print('%s %s' % (n, v))
        if not bs[3]:
            print('%s %s' % ('(batch file)', bs[0]))


def cmd_batch_file(root, base, everything):
    """The text of .tools/release-batch for the batch of the committed data and the base V: what the first wave writes."""
    tag = last_tag(root)
    names = members(root, tag, everything)
    off, _ = offsets(root, names)
    sys.stdout.write(batch_text(base, [(n, bump(base, off[n]), off[n]) for n in names], 'all' if everything else 'changed'))


def cmd_check_pins(root, name, base, everything):
    """The in-batch pins of the work tree Chart.yaml of NAME (just written by bump-pins) must be the computed versions of their dependencies."""
    names = members(root, last_tag(root), everything)
    if name not in names:
        fail('%s is not a chart of the batch' % name)
    off, deps = offsets(root, names)
    ver = versions_of(base, off)
    try:
        meta = yaml.safe_load(open(os.path.join(root, 'charts', name, 'Chart.yaml'), encoding='utf-8').read())
    except (OSError, yaml.YAMLError, UnicodeDecodeError, RecursionError) as e:
        fail('cannot read charts/%s/Chart.yaml: %s' % (name, str(e)[:80]))
    if not isinstance(meta, dict):
        fail('charts/%s/Chart.yaml is not a mapping' % name)
    for dep, pin in internal_dependencies(root, name, meta):
        if dep in deps[name] and pin != ver[dep]:
            print('pin-not-in-batch %s pins %s %s, the version released in this batch is %s' % (name, dep, pin if VERSION_RE.fullmatch(pin) else repr(pin[:20]), ver[dep]))


def cmd_status(root, only=None, version=None, everything=False):
    tag = last_tag(root)
    index = published(root)
    names = charts(root)
    wb = work_branch(root)
    rc, branch = git(root, 'branch', '--show-current')
    rc2, dirty = git(root, 'status', '--short')
    if rc != 0 or rc2 != 0:
        fail('cannot read the branch or the state of the tree')
    rc3, counts = git(root, 'rev-list', '--left-right', '--count', 'origin/%s...%s' % (wb, wb))
    repo_release = read_repo_release(root)
    print('branch: %s' % (branch or 'detached'))
    print('tree: %s' % ('clean' if not dirty else '%d change(s)' % len(dirty.splitlines())))
    if rc3 == 0 and counts:
        behind, ahead = counts.split()
        print('%s-vs-origin: ahead %s, behind %s (as of the last fetch)' % (wb, ahead, behind))
    print('last-tag: %s' % (tag or 'none'))
    print('repo-release: %s' % repo_release)
    base = sorted([v for v in {repo_release, tag} if v], key=vtuple)
    nxt = list(base[-1].split('.')) if base else ['0', '0', '0']
    # at most one step per release commit and per tag, plus two: a version that is free is found by then (a bug, or a history that says otherwise, ends in exit 2, never in a loop)
    try:
        r = subprocess.run(GIT + ['-C', root, 'for-each-ref', '--format=%(refname)', 'refs/tags'], capture_output=True, env=git_env())
    except OSError as e:
        fail('git cannot be run: %s' % e)
    if r.returncode != 0 or r.stderr.strip():
        fail('cannot list the tags (a broken ref, or a git that fails): %s' % r.stderr.decode('utf-8', 'replace').strip()[:120])
    tags = set(r.stdout.decode('utf-8', 'replace').split())
    steps = sum(len(rows) for rows in release_commits(root).values()) + len(tags) + 2
    while True:
        steps -= 1
        if steps < 0:
            fail('no free version found above %s' % '.'.join(nxt))
        nxt[-1] = str(int(nxt[-1]) + 1)
        if 'refs/tags/' + '.'.join(nxt) not in tags and not version_used(root, '.'.join(nxt)):
            break
    nxt = '.'.join(nxt)
    print('next-free-version: %s (the next one that is not a tag HERE and that no release commit of a chart set, even a reverted one: the tag check of a release also reads both remotes)' % nxt)
    print('index: the committed index of the main release, as of the last make publish')
    batch = members(root, tag, everything)
    print('batch-set: %s' % ('every chart (RELEASE_ALL=true)' if everything else 'the charts changed since the last tag and not closed'))
    st = {n: state(root, n, index) for n in batch}
    for g in GROUPS:
        if only and g != only:
            continue
        gm = [n for n in names if group_of(n) == g]
        ch = [n for n in gm if n in st]
        print('group %s: %d charts, %d changed since the last tag (pending %d, release commit made %d, published %d)' % (
            g, len(gm), len(ch), sum(1 for n in ch if st[n] == 'pending'), sum(1 for n in ch if st[n] == 'released'), sum(1 for n in ch if st[n] == 'published')))
    base_v = version or nxt
    off, _ = offsets(root, batch)
    ver = versions_of(base_v, off)
    print('computed set for the base %s (each chart one version above its highest dependency released in the same batch, V when it has none):' % base_v)
    top = max(off.values()) if off else 0
    for k in range(top + 1 if off else 0):
        wave = sorted(n for n in batch if off[n] == k and (not only or group_of(n) == only))
        print('  wave %d, version %s, %d chart(s): %s' % (k, bump(base_v, k), len(wave), ' '.join('%s[%s]' % (n, st[n][0]) for n in wave)))
    if off:
        print('highest: %s (make release-close VERSION=%s once the batch is complete)' % (bump(base_v, top), bump(base_v, top)))
    bs = batch_state(root, tag, repo_release)
    open_ = ['%s %s' % (n, v) for n, v in bs[3]] if bs else []
    if bs:
        print('batch-file: base %s, highest %s, %d chart(s), %d released' % (bs[0], bs[1], len(bs[2]), len(bs[3])))
    # the WHOLE lists, never cut: the skills (/publish, /release-all) and the owner read every row of them, a half published chart among the thirteenth and the following would not be seen
    print('open-batch: %s' % (', '.join(open_) if open_ else 'none'))
    un = ['%s %s' % (n, v) for n, v in unpublished(root)]
    print('released-not-published: %s' % (', '.join(un) if un else 'none'))


def main(argv):
    if len(argv) < 3 or not os.path.isdir(os.path.join(argv[1], 'charts')):
        print(__doc__, file=sys.stderr)
        return 2
    require_full_history(argv[1])
    root, verb, rest = argv[1], argv[2], argv[3:]
    if verb == 'release-commit':
        if len(rest) != 2 or not re.fullmatch(r'[a-z0-9][a-z0-9-]*', rest[0]) or not VERSION_RE.fullmatch(rest[1]):
            print(__doc__, file=sys.stderr)
            return 2
        print(release_commit_at(root, rest[0], rest[1]))
        return 0
    if verb == 'head-subject-is':
        # the read-back of a release commit: a hook, commit.cleanup or a comment character can rewrite the subject, and a commit whose subject is not the one that was written is invisible to the gates
        if len(rest) != 3 or not re.fullmatch(r'[a-z0-9][a-z0-9-]*', rest[0]) or not VERSION_RE.fullmatch(rest[1]):
            print(__doc__, file=sys.stderr)
            return 2
        chart, version = rest[0], rest[1]
        # the argument is the bytes of the message whatever the locale: a non UTF-8 locale decodes them as other characters (the arrow of the subject), and the bytes are given back here
        text = os.fsencode(rest[2]).decode('utf-8', 'replace')
        rc, head = git(root, 'rev-parse', 'HEAD')
        if rc != 0 or not re.fullmatch(r'[0-9a-f]{40}', head):
            fail('cannot read HEAD')
        got, want = commit_subjects(root, [head])[head], subject_of(text)
        if got != want:
            print('release-status: the subject of HEAD is %r, the one that was written is %r' % (got[:160], want[:160]), file=sys.stderr)
            return 1
        # a hook that rewrites the index (the version of Chart.yaml) leaves the subject alone: the commit must also hold the version that the subject names
        if release_commit_version(root, chart, head) != version:
            print('release-status: HEAD is not a release commit of %s at %s: its Chart.yaml does not hold that version (a pre-commit hook that rewrites the files?)' % (chart, version), file=sys.stderr)
            return 1
        return 0
    ver = lambda v: bool(VERSION_RE.fullmatch(v))
    everything = '--all' in rest
    args = [a for a in rest if a != '--all']
    opts = {}
    while args:
        if len(args) < 2 or args[0] not in ('--group', '--version', '--highest', '--chart'):
            print(__doc__, file=sys.stderr)
            return 2
        opts[args[0]] = args[1]
        args = args[2:]
    if '--version' in opts and not ver(opts['--version']) or '--highest' in opts and not ver(opts['--highest']):
        print(__doc__, file=sys.stderr)
        return 2
    group = opts.get('--group')
    if group is not None and group not in GROUPS + ('all',):
        print(__doc__, file=sys.stderr)
        return 2
    if '--chart' in opts and not NAME_RE.fullmatch(opts['--chart']):
        print(__doc__, file=sys.stderr)
        return 2
    if verb == 'status' and '--highest' not in opts and '--chart' not in opts:
        cmd_status(root, None if group in (None, 'all') else group, opts.get('--version'), everything)
    elif verb == 'batch-file' and set(opts) == {'--version'}:
        cmd_batch_file(root, opts['--version'], everything)
    elif verb == 'check-pins' and set(opts) == {'--chart', '--version'}:
        cmd_check_pins(root, opts['--chart'], opts['--version'], everything)
    elif verb == 'plan' and '--version' in opts and '--highest' not in opts and '--chart' not in opts:
        cmd_plan(root, opts['--version'], group, everything)
    elif verb == 'versions' and ('--version' in opts) != ('--highest' in opts) and group is None and '--chart' not in opts:
        cmd_versions(root, opts.get('--version'), opts.get('--highest'), everything)
    elif verb == 'close-blockers' and '--highest' in opts and len(opts) == 1:
        cmd_close_blockers(root, opts['--highest'], everything)
    elif verb == 'open-batch' and not opts and not everything:
        cmd_open_batch(root)
    elif verb == 'version-used' and set(opts) == {'--chart', '--version'} and not everything:
        if version_used(root, opts['--version'], opts['--chart']):
            print('used')
    elif verb == 'unpublished' and not opts and not everything:
        cmd_unpublished(root)
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv))
    except (RecursionError, UnicodeDecodeError, MemoryError) as e:
        fail('an input could not be read (%s)' % type(e).__name__)
    except Exception as e:    # never a traceback: the cli stops on any non-zero status, and 2 is the status of a refusal
        fail('unexpected error (%s): %s' % (type(e).__name__, str(e)[:80]))
