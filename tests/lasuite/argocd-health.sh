#!/usr/bin/env bash
# Test (no cluster, needs lua and python3 with PyYAML) of the Lua health checks of charts/cluster-lasuite/examples/argocd-health.yaml:
# every check runs in a sandbox with the base library only (no string, math, table: what Argo CD gives a custom check without
# useOpenLibs) on sample objects, and its status is compared with the expected one.
# Usage: tests/lasuite/argocd-health.sh [health file]
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
FILE=${1:-$ROOT/charts/cluster-lasuite/examples/argocd-health.yaml}
command -v lua >/dev/null 2>&1 || { echo "skip: lua is not installed"; exit 0; }
exec python3 -I - "$FILE" <<'PY'
import subprocess, sys, tempfile, os
import yaml

checks = {(c['group'], c['kind']): c['check'] for c in yaml.safe_load(open(sys.argv[1]))['spec']['resourceHealthChecks']}


def lua(v):
    if isinstance(v, dict):
        return '{' + ','.join('[%s]=%s' % (lua(k), lua(x)) for k, x in v.items()) + '}'
    if isinstance(v, list):
        return '{' + ','.join(lua(x) for x in v) + '}'
    if isinstance(v, bool):
        return 'true' if v else 'false'
    if isinstance(v, (int, float)):
        return str(v)
    return '"' + str(v).replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'


def run(key, obj):
    script = checks[key]
    prog = ('local obj = %s\n'
            'local env = {obj=obj, ipairs=ipairs, pairs=pairs, tostring=tostring, tonumber=tonumber, type=type}\n'
            'local f = assert(load(%s, "check", "t", env))\n'
            'local hs = f()\n'
            'io.write(tostring(hs.status), "|", tostring(hs.message))\n') % (lua(obj), lua(script))
    with tempfile.NamedTemporaryFile('w', suffix='.lua', delete=False) as t:
        t.write(prog)
    try:
        r = subprocess.run(['lua', t.name], capture_output=True, text=True)
    finally:
        os.unlink(t.name)
    if r.returncode != 0:
        return 'ERROR', r.stderr.strip()
    status, _, msg = r.stdout.partition('|')
    return status, msg


def cond(t, s, reason='', msg='', gen=None):
    c = {'type': t, 'status': s, 'reason': reason, 'message': msg}
    if gen is not None:
        c['observedGeneration'] = gen
    return c


SP, SU = ('lasuite.startx.fr', 'SuitePlatform'), ('lasuite.startx.fr', 'Suite')
SUB, APP = ('operators.coreos.com', 'Subscription'), ('argoproj.io', 'Application')
cases = [
    (SP, 'no status yet', {'metadata': {'generation': 1}}, 'Progressing'),
    (SP, 'Available=True', {'metadata': {'generation': 2}, 'status': {'conditions': [cond('Available', 'True', 'Reconciled', 'ready', 2)]}}, 'Healthy'),
    (SP, 'component not ready', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Available', 'False', 'ComponentNotReady', 'opensearch'), cond('Progressing', 'True')]}}, 'Progressing'),
    (SP, 'Degraded=True (namespace conflict)', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Available', 'False'), cond('Degraded', 'True', 'NamespaceConflict', 'owned by another platform')]}}, 'Degraded'),
    (SP, 'Available written for an older generation', {'metadata': {'generation': 3}, 'status': {'conditions': [cond('Available', 'True', 'Reconciled', 'ready', 2)]}}, 'Progressing'),
    (SP, 'Degraded=False is not a failure', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Degraded', 'False'), cond('Available', 'True')]}}, 'Healthy'),
    (SU, 'Available and AppsReady', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Available', 'True'), cond('AppsReady', 'True')]}}, 'Healthy'),
    (SU, 'Available but apps not ready', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Available', 'True'), cond('AppsReady', 'False', 'AppsNotReady', 'docs')]}}, 'Progressing'),
    (SU, 'AppsReady missing', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Available', 'True')]}}, 'Progressing'),
    (SU, 'AppsReady without Available', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('AppsReady', 'True')]}}, 'Progressing'),
    (SU, 'Degraded=True (platform not found)', {'metadata': {'generation': 1}, 'status': {'conditions': [cond('Degraded', 'True', 'PlatformNotFound', 'no platform demo')]}}, 'Degraded'),
    (APP, 'Application Healthy', {'status': {'health': {'status': 'Healthy'}}}, 'Healthy'),
    (APP, 'Application Degraded', {'status': {'health': {'status': 'Degraded', 'message': 'x'}}}, 'Degraded'),
    (APP, 'Application without status', {}, 'Progressing'),
    (SUB, 'Subscription installed', {'spec': {'installPlanApproval': 'Automatic'}, 'status': {'state': 'AtLatestKnown', 'installedCSV': 'lsn-operator.v0.10.0', 'conditions': [cond('CatalogSourcesUnhealthy', 'False')]}}, 'Healthy'),
    (SUB, 'Subscription resolution failed', {'spec': {'installPlanApproval': 'Automatic'}, 'status': {'state': 'UpgradePending', 'conditions': [cond('ResolutionFailed', 'True')]}}, 'Degraded'),
    (SUB, 'Subscription without status', {'spec': {}}, 'Progressing'),
]
bad = 0
for key, name, obj, want in cases:
    got, msg = run(key, obj)
    ok = got == want
    bad += not ok
    print('%s   %-12s %-48s %-11s %s' % ('ok  ' if ok else 'FAIL', key[1], name, got, msg.replace('\n', ' ')[:70]))
print('summary: %d passed, %d failed' % (len(cases) - bad, bad))
sys.exit(1 if bad else 0)
PY
