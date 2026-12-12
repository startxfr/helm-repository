#!/usr/bin/env bash
# Tests (helm and python3 with PyYAML, no cluster, no network) that charts/cluster-kargo ships no admin credential:
#   - none of the values files (values.yaml, values-demo.yaml, values-startx.yaml, values-startx_noinfra.yaml) renders
#     ADMIN_ACCOUNT_PASSWORD_HASH, ADMIN_ACCOUNT_TOKEN_SIGNING_KEY or a Secret kargo-api (the credentials come from the existing
#     Secret kargo-api-admin, created outside Git) and the API Deployment reads that Secret;
#   - the chart holds no bcrypt hash, no tokenSigningKey value and no plaintext password in its files;
#   - with kargo.api.secret.name="" and no value the render fails, and it renders when both values are given (Helm CLI use).
# Usage: tests/kargo/admin-secret.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
command -v helm >/dev/null 2>&1 || { echo "FAIL helm is not installed"; exit 1; }
CHART=$ROOT/charts/cluster-kargo
[[ -d $CHART/charts ]] || { echo "FAIL the dependencies are missing: run helm dependency build on charts/cluster-kargo first (a skip would prove nothing)"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for f in values.yaml values-demo.yaml values-startx.yaml values-startx_noinfra.yaml; do
  helm template t "$CHART" -f "$CHART/$f" > "$W/$f.out" 2> "$W/$f.err" || { echo "FAIL $f does not render: $(head -3 "$W/$f.err")"; exit 1; }
done
if helm template t "$CHART" --set kargo.api.secret.name= > /dev/null 2> "$W/empty.err"; then EMPTY=rendered; else EMPTY=failed; fi
if helm template t "$CHART" --set kargo.api.secret.name= --set kargo.api.adminAccount.passwordHash=fake-hash-for-test --set kargo.api.adminAccount.tokenSigningKey=fake-key-for-test > "$W/inline.out" 2>> "$W/empty.err"; then INLINE=rendered; else INLINE=failed; fi
exec python3 -I - "$CHART" "$W" "$EMPTY" "$INLINE" <<'PY'
import os, re, sys
import yaml

chart, work, empty, inline = sys.argv[1:5]
PASS = FAIL = 0


def check(ok, msg):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + msg)
    else:
        FAIL += 1
        print('FAIL ' + msg)


FILES = ['values.yaml', 'values-demo.yaml', 'values-startx.yaml', 'values-startx_noinfra.yaml']
for f in FILES:
    text = open(os.path.join(work, f + '.out')).read()
    docs = [d for d in yaml.safe_load_all(text) if d]
    leaked = [k for k in ('ADMIN_ACCOUNT_PASSWORD_HASH', 'ADMIN_ACCOUNT_TOKEN_SIGNING_KEY') if k in text]
    secrets = [d['metadata']['name'] for d in docs if d.get('kind') == 'Secret' and d['metadata']['name'] == 'kargo-api']
    check(not leaked and not secrets, '%s renders no admin credential and no Secret kargo-api%s' % (f, ' (found: %s)' % ' '.join(leaked + secrets) if leaked or secrets else ''))
    api = [d for d in docs if d.get('kind') == 'Deployment' and d['metadata']['name'] == 'kargo-api']
    refs = [e['secretRef']['name'] for d in api for c in d['spec']['template']['spec']['containers'] for e in c.get('envFrom', []) if 'secretRef' in e]
    check(api and refs == ['kargo-api-admin'], '%s: the API Deployment reads the Secret kargo-api-admin (%s)' % (f, ' '.join(refs) or 'none'))

hits = []
for dirpath, dirs, files in os.walk(chart):
    dirs[:] = [d for d in dirs if d != 'charts']  # the downloaded dependencies are not ours
    for name in files:
        path = os.path.join(dirpath, name)
        text = open(path, errors='replace').read()
        rel = os.path.relpath(path, chart)
        if re.search(r'\$2[aby]\$\d\d\$[./A-Za-z0-9]{40,}', text):
            hits.append(rel + ': bcrypt hash')
        if re.search(r'(?m)^\s*tokenSigningKey:\s*["\']?[A-Za-z0-9+/=_-]{8,}', text):
            hits.append(rel + ': tokenSigningKey value')
        if re.search(r'(?i)password:\s*[A-Za-z0-9]{6,}\)', text):
            hits.append(rel + ': plaintext password')
check(not hits, 'no bcrypt hash, tokenSigningKey value or plaintext password in the chart files%s' % (' (%s)' % '; '.join(hits) if hits else ''))
check(empty == 'failed', 'with kargo.api.secret.name empty and no value the render fails (%s)' % empty)
check(inline == 'rendered', 'with kargo.api.secret.name empty and both values given the render works (%s)' % inline)
inline_text = open(os.path.join(work, 'inline.out')).read() if inline == 'rendered' else ''
check('ADMIN_ACCOUNT_TOKEN_SIGNING_KEY' in inline_text, 'and the upstream chart then builds the Secret kargo-api')
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
