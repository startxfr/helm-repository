#!/usr/bin/env bash
# Tests (helm and python3 with PyYAML, no cluster, no network) of the SecurityContextConstraints of charts/cluster-opensearch:
#   - the volumes are listed sorted, as the API server stores them (Argo CD compares lists in order: an unsorted list leaves the
#     Application OutOfSync forever);
#   - priority is rendered (null) and userNamespaceLevel is AllowHostLevel by default, the values the API server adds;
#   - scc.userNamespaceLevel="" leaves the field out (OpenShift release whose SCC API has no userNamespaceLevel);
#   - the schema refuses a value that is not AllowHostLevel, RequirePodLevel or empty.
# Usage: tests/opensearch/scc.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHART=$ROOT/charts/cluster-opensearch
command -v helm >/dev/null 2>&1 || { echo "FAIL helm is not installed"; exit 1; }
[[ -d $CHART/charts ]] || { echo "FAIL the dependencies are missing: run helm dependency build on charts/cluster-opensearch first (a skip would prove nothing)"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
helm template t "$CHART" --set scc.enabled=true > "$W/default.yaml" 2> "$W/err" || { echo "FAIL the chart does not render: $(head -3 "$W/err")"; exit 1; }
helm template t "$CHART" --set scc.enabled=true --set scc.userNamespaceLevel= > "$W/empty.yaml" 2>> "$W/err" || { echo "FAIL scc.userNamespaceLevel empty does not render: $(head -3 "$W/err")"; exit 1; }
if helm template t "$CHART" --set scc.enabled=true --set scc.userNamespaceLevel=Bogus > /dev/null 2> "$W/bogus.err"; then BOGUS=accepted; else BOGUS=refused; fi
exec python3 -I - "$W/default.yaml" "$W/empty.yaml" "$BOGUS" <<'PY'
import sys
import yaml

default, empty, bogus = sys.argv[1:4]
PASS = FAIL = 0


def check(ok, msg):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + msg)
    else:
        FAIL += 1
        print('FAIL ' + msg)


def scc(path):
    return [d for d in yaml.safe_load_all(open(path)) if d and d['kind'] == 'SecurityContextConstraints']


d, e = scc(default), scc(empty)
check(len(d) == 1 and len(e) == 1, 'one SecurityContextConstraints is rendered')
if d and e:
    d, e = d[0], e[0]
    check(d['volumes'] == sorted(d['volumes']), 'the volumes are sorted: %s' % d['volumes'])
    check('priority' in d and d['priority'] is None, 'priority is rendered as null')
    check(d.get('userNamespaceLevel') == 'AllowHostLevel', 'userNamespaceLevel is AllowHostLevel by default')
    check('userNamespaceLevel' not in e, 'userNamespaceLevel is left out when scc.userNamespaceLevel is empty')
check(bogus == 'refused', 'the schema refuses scc.userNamespaceLevel=Bogus (%s)' % bogus)
print('%d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
