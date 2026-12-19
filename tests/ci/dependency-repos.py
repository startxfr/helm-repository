#!/usr/bin/env python3
# Tests of .github/scripts/dependency-repos.py (no http:// repository in the dependencies[] of a chart), and of its three mutants:
# each mutant of the rule (a weaker prefix, no strip, no case fold) must fail at least one case. Each case is a throw-away charts/ tree in
# a temporary directory; the real charts/ must pass. Only the script is called (not the whole ci-check static run).
# Python 3 with PyYAML, no helm, no network. Usage: python3 -I tests/ci/dependency-repos.py
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
CHECK = os.path.join(ROOT, '.github', 'scripts', 'dependency-repos.py')
HEAD = 'apiVersion: v2\nname: c\nversion: 21.3.1\ntype: application\n'
HTTPS = 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/21'
TMP = tempfile.mkdtemp(prefix='dependency-repos-', dir=os.environ.get('TMPDIR') or None)
PASS = 0
FAIL = 0


def chart(text, check=CHECK, name='Chart.yaml'):
    """(rc, output) of the check on a charts/ tree that holds one file (Chart.yaml by default) with this text"""
    d = tempfile.mkdtemp(dir=TMP)
    os.makedirs(os.path.join(d, 'charts', 'c'))
    with open(os.path.join(d, 'charts', 'c', name), 'w', encoding='utf-8', newline='') as f:
        f.write(text)
    r = subprocess.run([sys.executable, '-I', check, os.path.join(d, 'charts')], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def report(label, ok):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + label)
    else:
        FAIL += 1
        print('FAIL ' + label)


def accepted(label, text, check=CHECK):
    rc, out = chart(text, check)
    report('%s (rc %d)' % (label, rc), rc == 0)


def refused(label, text, check=CHECK, must=None, name='Chart.yaml'):
    rc, out = chart(text, check, name)
    ok = rc == 1 and 'FAIL' in out and (must is None or must in out)
    report('%s (rc %d)' % (label, rc), ok)


def dep(repo_line):
    return HEAD + 'dependencies:\n  - name: project\n    version: 21.3.1\n    ' + repo_line + '\n'


CASES = []  # (label, text, expected) with expected 'ok' or 'refused'


def case(label, text, expected='ok'):
    CASES.append((label, text, expected))


# the cases of the first version of the rule (kept)
case('an https repository in dependencies[] is accepted', dep('repository: ' + HTTPS))
case('an http repository in a block dependency is refused', dep('repository: http://sx-helm-repository-prod.s3-website.eu-west-3.amazonaws.com/21'), 'refused')
case("an http repository in single quotes is refused", dep("repository: 'http://charts.example.com/x'"), 'refused')
case('an upper case HTTP:// repository is refused', dep('repository: "HTTP://charts.example.com/x"'), 'refused')
case('an http repository in a flow list is refused', HEAD + 'dependencies: [{name: project, version: 1.0.0, repository: "http://charts.example.com/x"}]\n', 'refused')
case('http in annotations, home and sources (not dependencies) is accepted',
     HEAD + 'annotations:\n  artifacthub.io/images: |\n    - http://example.com/a\nhome: http://example.com/\nsources:\n  - http://example.com/src\n' + 'dependencies:\n  - name: project\n    repository: ' + HTTPS + '\n    version: "1.0.0"\n')
case('http only in a comment of dependencies[] is accepted',
     HEAD + 'dependencies:\n  # was repository: http://charts.example.com/old\n  - name: project\n    repository: ' + HTTPS + ' # http://example.com\n    version: "1.0.0"\n')
case('an oci:// repository is accepted, a file:// one is refused (only https and oci are allowed)',
     HEAD + 'dependencies:\n  - name: oci\n    repository: oci://registry.example.com/charts\n    version: "1.0.0"\n')
case('a file:// repository is refused (no chart needs it)', HEAD + 'dependencies:\n  - name: local\n    repository: file://../local\n    version: "1.0.0"\n', 'refused')
case('an alias repository (@name) is refused', dep('repository: "@myrepo"'), 'refused')
case('an alias key (alias:) is refused', HEAD + 'dependencies:\n  - name: project\n    alias: other\n    repository: "@myrepo"\n    version: 1.0.0\n', 'refused')
case('a bare name repository is refused', dep('repository: myrepo'), 'refused')
case('an unknown scheme (ftp://) is refused', dep('repository: ftp://charts.example.com/x'), 'refused')
case('a dependency with no repository key is refused', HEAD + 'dependencies:\n  - name: project\n    version: 1.0.0\n', 'refused')
case('an https repository with a leading blank is accepted', dep('repository: " ' + HTTPS + '"'))
case('an upper case HTTPS:// is accepted (the scheme is case-insensitive)', dep('repository: "HTTPS://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/21"'))
case('a chart without dependencies is accepted', HEAD + 'description: no dependency\n')
case('a repository key outside dependencies[] is not read', HEAD + 'repository: http://example.com/not-a-dependency\n' + 'dependencies:\n  - name: project\n    repository: ' + HTTPS + '\n    version: "1.0.0"\n')
case('an http repository with CRLF line endings is refused', (dep('repository: http://charts.example.com/x')).replace('\n', '\r\n'), 'refused')

# the forms that the regex of the first version missed (each refused, by the parser)
case('a value on the next line, plain', HEAD + 'dependencies:\n  - name: project\n    repository:\n      http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('a value on the next line, double-quoted', HEAD + 'dependencies:\n  - name: project\n    repository:\n      "http://charts.example.com/x"\n    version: 1.0.0\n', 'refused')
case('a quoted key', HEAD + 'dependencies:\n  - name: project\n    "repository": http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('a tag on the value', dep('repository: !!str http://charts.example.com/x'), 'refused')
case('an anchor on the value', dep('repository: &r http://charts.example.com/x'), 'refused')
case('a double-quoted escape that spells http', dep('repository: "\\x68ttp://charts.example.com/x"'), 'refused')
case('a double-quoted fold (a backslash at the end of a line)', HEAD + 'dependencies:\n  - name: project\n    repository: "ht\\\n      tp://charts.example.com/x"\n    version: 1.0.0\n', 'refused')
case('a block scalar (>-)', HEAD + 'dependencies:\n  - name: project\n    repository: >-\n      http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('dependencies with a space before the colon', HEAD + 'dependencies :\n  - name: project\n    repository: http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('a quoted dependencies key', HEAD + '"dependencies":\n  - name: project\n    repository: http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('a document indented by one space', ''.join(' ' + line for line in dep('repository: http://charts.example.com/x').splitlines(True)), 'refused')
case('a leading space inside the quotes', dep('repository: " http://charts.example.com/x"'), 'refused')
case('an http value after the quotes are removed by a tab', dep('repository:\thttp://charts.example.com/x'), 'refused')
case('a repository that is a number is refused (not a string)', dep('repository: 12'), 'refused')
case('dependencies that is a mapping, not a list', HEAD + 'dependencies:\n  name: project\n  repository: http://charts.example.com/x\n', 'refused')
case('a dependency entry that is a string, not a mapping', HEAD + 'dependencies:\n  - "http://charts.example.com/x"\n', 'refused')
case('a Chart.yaml that does not parse is a failure, never a pass', HEAD + 'dependencies: [\n', 'refused')
case('a duplicate repository key (https, then http) is refused', HEAD + 'dependencies:\n  - name: project\n    repository: ' + HTTPS + '\n    repository: http://charts.example.com/x\n    version: 1.0.0\n', 'refused')
case('two YAML documents in Chart.yaml are refused', HEAD + '---\n' + HEAD, 'refused')
case('an http repository in the second of two dependencies is refused', HEAD + 'dependencies:\n  - name: a\n    repository: ' + HTTPS + '\n  - name: b\n    repository: HTTP://charts.example.com/x\n', 'refused')
case('an https repository on another host is accepted (the allowlist is by scheme)', dep('repository: https://charts.example.com/x'))
case('an https value with an http comment is accepted', dep('repository: ' + HTTPS + '  # http://example.com'))
case('an unhashable key is refused with a clean line, not a traceback', HEAD + '? [a, b]\n: x\n', 'refused')
case('a merge key that carries an http repository is refused', HEAD + 'base: &b\n  repository: http://charts.example.com/x\ndependencies:\n  - <<: *b\n    name: project\n', 'refused')
case('a non-breaking space before http:// is refused', dep('repository:\u00a0http://charts.example.com/x'), 'refused')

for label, text, expected in CASES:
    if expected == 'ok':
        accepted(label, text)
    else:
        refused(label, text)

# requirements.yaml (apiVersion v1 charts) is read the same way
REQ = 'dependencies:\n  - name: project\n    repository: http://charts.example.com/x\n    version: 1.0.0\n'
report('a requirements.yaml with an http repository is refused (rc %d)' % chart(REQ, CHECK, 'requirements.yaml')[0],
       chart(REQ, CHECK, 'requirements.yaml')[0] == 1)
report('a requirements.yaml with an https repository is accepted (rc %d)' % chart(REQ.replace('http://', 'https://'), CHECK, 'requirements.yaml')[0],
       chart(REQ.replace('http://', 'https://'), CHECK, 'requirements.yaml')[0] == 0)

# the finding names the file and the index of the dependency, never the URL
rc, out = chart(dep('repository: http://charts.example.com/x-secret-path'))
report('the finding names dependencies[0] and not the URL (rc %d)' % rc, rc == 1 and 'dependencies[0]' in out and 'x-secret-path' not in out)

# no chart found is not an empty pass
d = tempfile.mkdtemp(dir=TMP)
os.makedirs(os.path.join(d, 'charts'))
r = subprocess.run([sys.executable, '-I', CHECK, os.path.join(d, 'charts')], capture_output=True, text=True)
report('a charts directory with no chart is not an empty pass (rc %d)' % r.returncode, r.returncode == 2)

# the real charts/ tree passes
r = subprocess.run([sys.executable, '-I', CHECK, os.path.join(ROOT, 'charts')], capture_output=True, text=True)
report('the real charts/ has no http:// dependency (rc %d) %s' % (r.returncode, (r.stdout + r.stderr)[:200]), r.returncode == 0)

# ci-check.sh runs the rule (checked by its text: the static run itself is not repeated here)
with open(os.path.join(ROOT, '.github', 'scripts', 'ci-check.sh'), encoding='utf-8') as f:
    report('ci-check.sh static calls the rule', 'dependency-repos.py' in f.read())


# the three mutants: each one must fail at least one case of the list above
def mutant(label, old, new):
    with open(CHECK, encoding='utf-8') as f:
        text = f.read()
    assert text.count(old) == 1, label
    d = tempfile.mkdtemp(dir=TMP)
    path = os.path.join(d, 'dependency-repos.py')
    with open(path, 'w', encoding='utf-8') as f:
        f.write(text.replace(old, new))
    bad = 0
    for lbl, txt, expected in CASES:
        rc, out = chart(txt, path)
        if (expected == 'ok' and rc != 0) or (expected == 'refused' and rc != 1):
            bad += 1
    report('mutant %s is caught by the cases (%d case(s) fail)' % (label, bad), bad > 0)


if '--no-mutants' not in sys.argv:
    mutant('M1 allowlist narrowed to one host', "value.strip().lower().startswith(ALLOWED_SCHEMES)", "value.strip().lower().startswith(('https://sx-', 'oci://'))")
    mutant('M2 no strip', "value.strip().lower().startswith(ALLOWED_SCHEMES)", "value.lower().startswith(ALLOWED_SCHEMES)")
    mutant('M3 no case fold', "value.strip().lower().startswith(ALLOWED_SCHEMES)", "value.strip().startswith(ALLOWED_SCHEMES)")

shutil.rmtree(TMP, ignore_errors=True)
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
