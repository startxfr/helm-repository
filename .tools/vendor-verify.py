#!/usr/bin/env python3
# Verified vendoring (DL1b): before a chart is packaged, each dependency that this repository serves is checked in the charts/ directory of
# the chart. The check is read only and uses no network: the vendored files, the Chart.yaml inside each one, and the COMMITTED index of the
# repository of the dependency (git cat-file blob HEAD:docs/repos/<repo>/index.yaml, read from the object database, never from the working
# tree or the helm cache). A dependency is served by this repository only when its repository URL is BASE_URL + "/" + <repo> exactly. An upstream
# dependency is an https or oci URL whose host (lower case) is one entry of UPSTREAM_DEPENDENCY_HOSTS (.tools/config, a reviewed list), with no
# userinfo, no port, no percent escape, no query and no fragment: it is listed and not checked. Everything else is a problem, an unknown https
# host included. A URL that names the bucket (its host or its bucket name) is refused in any other form, as a second line of defence. Not
# detectable by design: another domain that fronts the bucket (a CloudFront distribution or a CNAME) is an ordinary https host, and a host of
# the list that serves other bytes is not detected either (the list is reviewed, the bytes are not checked).
# Helm vendors one file per name and version (name-version.tgz): the aliases of one declaration (same name, version and repository) share that
# file; the same name and version from two repositories is a problem, since one file cannot be checked against two indexes. Anything else is a
# problem: exit 1, nothing may be packaged.
# Usage: python3 -I vendor-verify.py ROOT CHART_DIR BASE_URL "UPSTREAM_HOST ..."
import hashlib
import os
import re
import stat
import subprocess
import sys
import tarfile
import urllib.parse

import yaml

# libyaml's C loader when this Python has it (the same result, several times faster), else the pure Python safe loader
LOADER = getattr(yaml, 'CSafeLoader', yaml.SafeLoader)
# no replace refs, no optional locks, no fsmonitor, no pager, no commit-graph, no graft file, no lazy fetch: the same reading as release-status.py
GIT = ['git', '--no-replace-objects', '--no-optional-locks', '-c', 'core.fsmonitor=false', '-c', 'core.pager=cat', '-c', 'core.commitGraph=false',
       '-c', 'advice.graftFileDeprecated=false']
# The committed index of a repository is read whole, and refused above this size; it is never parsed in part. The index of 21 was 9,390,513
# bytes at 2026-12-28. Raise this constant after review when an index grows past it.
MAX_INDEX_BYTES = 32 << 20
MAX_YAML = 1 << 20          # the Chart.yaml of the chart: refused above this size, never read in part
MAX_CHART_YAML = 64 << 10   # the Chart.yaml inside a vendored package
VERSION_RE = re.compile(r'[0-9]+\.[0-9]+\.[0-9]+\Z')
DNS_NAME = re.compile(r'[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*\Z')
PROBLEMS = []


def problem(msg):
    PROBLEMS.append(msg)
    print('vendor-verify: ' + msg, file=sys.stderr)


def git_env():
    """No GIT_* variable of the caller (GIT_DIR, GIT_INDEX_FILE, GIT_CONFIG_* would change what is read), no graft file, no lazy fetch."""
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env['GIT_GRAFT_FILE'] = os.devnull
    env['GIT_NO_LAZY_FETCH'] = '1'
    return env


def git_output(root, args):
    """The standard output of one git command of ROOT, or None when it fails."""
    proc = subprocess.run(GIT + ['-C', root] + args, env=git_env(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return proc.stdout if proc.returncode == 0 else None


def load_yaml(data):
    """The parsed YAML of data. An anchor or an alias is refused before anything is built: helm writes neither, and an alias must not stall a
    release. A malformed document raises yaml.YAMLError, a refused one ValueError."""
    for event in yaml.parse(data, Loader=LOADER):
        if isinstance(event, yaml.AliasEvent) or getattr(event, 'anchor', None):
            raise ValueError('an anchor or an alias')
    loader = LOADER(data)
    try:
        return loader.get_single_data()
    finally:
        loader.dispose()


def committed_index(root, repo, cache):
    """The parsed index of the repository at HEAD, or None (a problem is recorded): not at HEAD, above MAX_INDEX_BYTES, or not a mapping of
    entries. The size is asked before the blob is read, so an index above the cap is never read in part."""
    if repo not in cache:
        cache[repo] = None
        spec = 'HEAD:docs/repos/%s/index.yaml' % repo
        listed = git_output(root, ['cat-file', '-s', spec])
        size = int(listed.decode().strip()) if listed is not None and listed.decode().strip().isdigit() else None
        if size is None:
            problem('the committed index docs/repos/%s/index.yaml cannot be read at HEAD' % repo)
        elif size > MAX_INDEX_BYTES:
            problem('the committed index docs/repos/%s/index.yaml is %d bytes, above MAX_INDEX_BYTES (%d) in vendor-verify.py: it is refused, '
                    'not read in part; raise that constant after review' % (repo, size, MAX_INDEX_BYTES))
        else:
            data = git_output(root, ['cat-file', 'blob', spec])
            index = None
            if data is not None and len(data) == size:
                try:
                    index = load_yaml(data)
                except (yaml.YAMLError, ValueError):
                    index = None
            if isinstance(index, dict) and isinstance(index.get('entries') or {}, dict):
                cache[repo] = index
            else:
                problem('the committed index docs/repos/%s/index.yaml cannot be read at HEAD (not parsed, or with an anchor or an alias)' % repo)
    return cache[repo]


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def chart_yaml_inside(path, name):
    """(name, version) of the Chart.yaml of the package, read without extracting anything; None when it is missing or not a regular file."""
    try:
        with tarfile.open(path, 'r:gz') as archive:
            member = archive.getmember(name + '/Chart.yaml')
            if not member.isreg() or member.size > MAX_CHART_YAML:
                return None
            data = archive.extractfile(member).read(MAX_CHART_YAML + 1)
    except (tarfile.TarError, KeyError, OSError, EOFError):
        return None
    if len(data) > MAX_CHART_YAML:
        return None
    try:
        parsed = load_yaml(data)
    except (yaml.YAMLError, ValueError):
        return None
    if not isinstance(parsed, dict):
        return None
    return str(parsed.get('name')), str(parsed.get('version'))


def shown(url):
    """A repository URL as it may be printed: a URL with credentials is never printed."""
    return '(URL with credentials, not shown)' if '@' in url else url


def classify(url, base_url, hosts):
    """How a repository URL of a dependency is checked: ('served', REPO) when it is exactly BASE_URL + "/" + REPO; ('upstream', None) when it is an
    https or oci URL of the reviewed list (hosts, lower case) with no userinfo, port, percent escape, query or fragment; ('problem', message)
    otherwise. The bucket test (its host or its bucket name in the raw text, any case) comes before the upstream rules."""
    prefix = base_url.rstrip('/') + '/'
    exact = re.fullmatch(re.escape(prefix) + r'([A-Za-z0-9][A-Za-z0-9._-]*)', url)
    if exact:
        return 'served', exact.group(1)
    base_host = (urllib.parse.urlsplit(base_url).hostname or '').lower()
    bucket = base_host.split('.')[0]
    lowered = url.lower()
    if (bucket and bucket in lowered) or (base_host and base_host in lowered):
        return 'problem', 'repository %s names the bucket but is not one repository of it (%s<repo>)' % (shown(url), prefix)
    if '%' in url:
        return 'problem', 'repository %s has a percent escape: refused (an escape can spell the bucket name)' % shown(url)
    try:
        parts = urllib.parse.urlsplit(url)
        port = parts.port
    except ValueError:
        return 'problem', 'repository %s cannot be parsed' % shown(url)
    scheme = parts.scheme.lower()
    if scheme not in ('https', 'oci'):
        return 'problem', 'repository %s has the scheme %s: only https and oci repositories can be upstream' % (shown(url), scheme or 'none')
    if parts.username is not None or parts.password is not None or port is not None or parts.query or parts.fragment:
        return 'problem', 'repository %s has credentials, a port, a query or a fragment: not an upstream repository' % shown(url)
    host = (parts.hostname or '').lower()
    if host not in hosts:
        return 'problem', ('repository %s is not a host of UPSTREAM_DEPENDENCY_HOSTS (%s): a new host is a reviewed config change'
                           % (shown(url), host or 'none'))
    return 'upstream', None


def chart_source(chart_dir):
    """The parsed Chart.yaml of the chart, or None (a problem is recorded). A file larger than MAX_YAML is refused, never read in part."""
    path = os.path.join(chart_dir, 'Chart.yaml')
    try:
        info = os.lstat(path)
    except OSError:
        problem('the chart has no Chart.yaml')
        return None
    if not stat.S_ISREG(info.st_mode):
        problem('Chart.yaml is not a regular file')
        return None
    if info.st_size > MAX_YAML:
        problem('Chart.yaml is larger than %d bytes: it is refused, not read in part' % MAX_YAML)
        return None
    with open(path, 'rb') as handle:
        data = handle.read(MAX_YAML + 1)
    if len(data) > MAX_YAML:
        problem('Chart.yaml is larger than %d bytes: it is refused, not read in part' % MAX_YAML)
        return None
    try:
        chart = load_yaml(data)
    except (yaml.YAMLError, ValueError):
        problem('Chart.yaml cannot be parsed, or has an anchor or an alias')
        return None
    if not isinstance(chart, dict):
        problem('Chart.yaml is not a mapping')
        return None
    return chart


def declared(deps, base_url, hosts):
    """The vendored files that the declarations of the chart need, as {name-version.tgz: declaration}. Declarations of the same name, version
    and repository (aliases) share one file; the same name and version from two repositories is a problem."""
    files = {}
    for dep in deps:
        if not isinstance(dep, dict):
            problem('a dependency is not a mapping')
            continue
        name, version, url = dep.get('name'), dep.get('version'), dep.get('repository')
        if not all(isinstance(v, str) and v for v in (name, version, url)):
            problem('a dependency has no name, version or repository')
            continue
        kind, value = classify(url, base_url, hosts)
        if kind == 'problem':
            problem(value)
        elif kind == 'served' and not VERSION_RE.match(version):
            problem('%s %s: the pin of a dependency served here is not X.Y.Z' % (name, version))
        fname = '%s-%s.tgz' % (name, version)
        seen = files.get(fname)
        if seen is None:
            files[fname] = {'name': name, 'version': version, 'repository': url, 'kind': kind, 'repo': value}
        elif seen['repository'] != url:
            problem('%s is declared from two repositories (%s and %s): one vendored file cannot be checked against two indexes'
                    % (fname, shown(seen['repository']), shown(url)))
    return files


def check_vendored(root, path, fname, dep, cache):
    """One vendored file: its digest is compared with the committed index before its content is opened (the cheap test first)."""
    if not stat.S_ISREG(os.lstat(path).st_mode):
        problem('%s is not a regular file' % fname)
        return
    name, version = dep['name'], dep['version']
    if dep['kind'] == 'upstream':
        print('vendor-verify: %s is an upstream dependency (%s): not checked' % (fname, shown(dep['repository'])))
        return
    repo = dep['repo']
    if dep['kind'] != 'served' or not VERSION_RE.match(version):
        return  # reported when the declarations were read
    index = committed_index(root, repo, cache)
    if index is None:
        return  # reported with the index
    items = (index.get('entries') or {}).get(name)
    entries = [e for e in (items if isinstance(items, list) else []) if isinstance(e, dict) and str(e.get('version')) == version]
    if len(entries) != 1:
        problem('%s: %d entries for %s %s in the committed index of %s (one is needed)' % (fname, len(entries), name, version, repo))
        return
    recorded = str(entries[0].get('digest') or '').lower()
    actual = sha256_of(path)
    if recorded != actual:
        problem('%s: sha256 %s differs from the digest %s of the committed index of %s' % (fname, actual, recorded or 'none', repo))
        return
    if chart_yaml_inside(path, name) != (name, version):
        problem('%s: its Chart.yaml does not name %s %s' % (fname, name, version))
        return
    print('vendor-verify: %s from repository %s: sha256 %s matches the committed index' % (fname, repo, actual[:12]))


def check_chart(root, chart_dir, base_url, hosts):
    chart = chart_source(chart_dir)
    if chart is None:
        return
    deps = chart.get('dependencies') or []
    if not isinstance(deps, list):
        problem('the dependencies of Chart.yaml are not a list')
        return
    expected = declared(deps, base_url, hosts)
    vendored = os.path.join(chart_dir, 'charts')
    if os.path.islink(vendored):
        problem('charts/ is a symbolic link')
        return
    if os.path.lexists(vendored) and not os.path.isdir(vendored):
        problem('charts/ is not a directory')
        return
    present = set(os.listdir(vendored)) if os.path.isdir(vendored) else set()
    for extra in sorted(present - set(expected)):
        problem('%s is in charts/ but is not a dependency of the chart' % extra)
    for missing in sorted(set(expected) - present):
        problem('%s is a dependency of the chart but is not in charts/' % missing)
    cache = {}
    for fname in sorted(present & set(expected)):
        check_vendored(root, os.path.join(vendored, fname), fname, expected[fname], cache)


def base_is_valid(base_url):
    """BASE_URL is https://<host>: one DNS name, no path, no query, no credentials. Any other base would make every URL look upstream."""
    try:
        parts = urllib.parse.urlsplit(base_url)
        host = parts.hostname
    except ValueError:
        return False
    return (parts.scheme == 'https' and bool(host) and DNS_NAME.match(host) is not None and parts.path in ('', '/') and not parts.query
            and not parts.fragment and parts.username is None and parts.password is None)


def main(argv):
    if len(argv) != 5:
        print('usage: vendor-verify.py ROOT CHART_DIR BASE_URL "UPSTREAM_HOST ..."', file=sys.stderr)
        return 2
    root, chart_dir, base_url, host_list = argv[1:]
    if not base_is_valid(base_url):
        problem('HELM_REPO_BASEURL must be https://<host> with no path, query or credentials (%s): nothing may be packaged' % shown(base_url))
        return 1
    hosts = host_list.split()
    if not hosts or any(DNS_NAME.match(h) is None for h in hosts):
        problem('UPSTREAM_DEPENDENCY_HOSTS must be a non-empty list of lower-case DNS names: nothing may be packaged')
        return 1
    check_chart(root, chart_dir, base_url, set(hosts))
    if PROBLEMS:
        print('vendor-verify: %d problem(s): nothing may be packaged' % len(PROBLEMS), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
