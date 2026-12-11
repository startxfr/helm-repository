#!/usr/bin/env bash
# Tests (helm and python3 with PyYAML, no cluster, no network) of the root of La Suite numerique, charts/cluster-argocd/values-aoa-lasuite.yaml
# and of values-lasuite-gitops.yaml:
#   - the root renders the AppProject lasuite and the Applications, all in openshift-gitops, and nothing else;
#   - application.vars given as a values object (what lsn-socle does) reaches the destination namespaces and the values of the Applications;
#   - the three namespaces the root creates (opensearch-operator, the platform and the Suite namespaces) carry the label
#     argocd.argoproj.io/managed-by, with the value of application.vars.argocdNamespace, and the platform namespace keeps its platform label;
#   - every Application is a Helm repository source at an exact version, the -project ones have no finalizer, the other ones have one,
#     and the Application sets every switch of its chart explicitly (an omitted switch causes a SharedResourceWarning);
#   - the health checks of values-lasuite-gitops.yaml are the ones of charts/cluster-lasuite/examples/argocd-health.yaml.
# Usage: tests/lasuite/root.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
command -v helm >/dev/null 2>&1 || { echo "skip: helm is not installed"; exit 0; }
ARGOCD=$ROOT/charts/cluster-argocd
[[ -d $ARGOCD/charts ]] || { echo "skip: run helm dependency update on charts/cluster-argocd first"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/vars.yaml" <<'E'
application:
  vars:
    domain: apps.corp.test
    platformNamespace: lasuite-prod
    suiteNamespace: lasuite-prod-suite
    platformName: prod
    s3SecretName: prod-s3
    cnpgSource: community-operators
E
helm template lasuite "$ARGOCD" -f "$ARGOCD/values-aoa-lasuite.yaml" -f "$W/vars.yaml" > "$W/root.yaml" 2> "$W/err" || { echo "FAIL the root does not render: $(head -3 "$W/err")"; exit 1; }
helm template lasuite "$ARGOCD" -f "$ARGOCD/values-aoa-lasuite.yaml" -f "$W/vars.yaml" --set application.vars.argocdNamespace=my-gitops > "$W/root-gitops.yaml" 2> "$W/err" || { echo "FAIL the root does not render with argocdNamespace: $(head -3 "$W/err")"; exit 1; }
exec python3 -I - "$ROOT" "$W/root.yaml" "$ARGOCD/values-aoa-lasuite.yaml" "$W/root-gitops.yaml" <<'PY'
import os, re, sys
import yaml

root, rendered, aoa, rendered_gitops = sys.argv[1:5]
PASS = FAIL = 0


def check(ok, msg):
    global PASS, FAIL
    if ok:
        PASS += 1
        print('ok   ' + msg)
    else:
        FAIL += 1
        print('FAIL ' + msg)


docs = [d for d in yaml.safe_load_all(open(rendered)) if d]
apps = [d for d in docs if d['kind'] == 'Application']
projects = [d for d in docs if d['kind'] == 'AppProject']
check(len(projects) == 1 and projects[0]['metadata']['name'] == 'lasuite' and len(apps) == 15 and len(docs) == 16,
      'the root renders the AppProject lasuite and 15 Applications, nothing else (%d objects)' % len(docs))
check(all(d['metadata'].get('namespace') == 'openshift-gitops' for d in docs), 'every object is in openshift-gitops')
check(all(d['spec']['project'] == 'lasuite' for d in apps), 'every Application is in the AppProject lasuite')
dests = {d['namespace'] for d in projects[0]['spec']['destinations']}
check({'lasuite-prod', 'lasuite-prod-suite'} <= dests and not any('{{' in x for x in dests), 'the AppProject destinations take the namespaces of the vars')
by = {a['metadata']['name']: a for a in apps}
EXPECTED = ['lasuite-certmanager-project', 'lasuite-certmanager-operator', 'lasuite-cloudnativedb-project', 'lasuite-cloudnativedb-operator',
            'lasuite-opensearch-project', 'lasuite-opensearch-operator', 'lasuite-opensearch-app', 'lasuite-project', 'lasuite-operator',
            'lasuite-rhbk-project', 'lasuite-rhbk-operator', 'lasuite-opensearch-bindings-app', 'lasuite-platform-app', 'lasuite-suite-project', 'lasuite-suite-app']
missing_apps = [n for n in EXPECTED if n not in by]
check(not missing_apps, 'the 15 Applications of the table are all there%s' % (' (missing: %s)' % ' '.join(missing_apps) if missing_apps else ''))


def values_of(name):
    return yaml.safe_load(by[name]['spec']['source']['helm']['values']) if name in by else None


if not missing_apps:
    check(by['lasuite-platform-app']['spec']['destination']['namespace'] == 'lasuite-prod'
          and by['lasuite-suite-app']['spec']['destination']['namespace'] == 'lasuite-prod-suite', 'the destination namespaces take the vars')
    suite_values = values_of('lasuite-suite-app')['suite']['spec']
    check(suite_values['domain'] == 'apps.corp.test' and suite_values['platformRef']['name'] == 'prod'
          and suite_values['components'][0]['external']['credentialsSecretRef']['name'] == 'prod-s3', 'the Suite values take domain, platformName and s3SecretName')
    cnpg = values_of('lasuite-cloudnativedb-operator')
    check(cnpg['operator']['subscription']['operator']['source']['name'] == 'community-operators', 'cnpgSource reaches the CloudNativePG subscription')
    LABEL = 'argocd.argoproj.io/managed-by'

    def namespace_labels(path, name):
        apps_ = {d['metadata']['name']: d for d in yaml.safe_load_all(open(path)) if d and d['kind'] == 'Application'}
        v = (yaml.safe_load(apps_[name]['spec']['source']['helm']['values']).get('project') or {}).get('project') or {}
        raw = v.get('additionalLabels') or ''
        return (yaml.safe_load(raw) if isinstance(raw, str) else raw) or {}

    for path, gitops_ns in ((rendered, 'openshift-gitops'), (rendered_gitops, 'my-gitops')):
        got = {n: namespace_labels(path, n).get(LABEL) for n in ('lasuite-opensearch-project', 'lasuite-rhbk-project', 'lasuite-suite-project')}
        check(set(got.values()) == {gitops_ns}, 'the three namespaces carry %s: %s (%s)' % (LABEL, gitops_ns, ' '.join('%s=%s' % kv for kv in sorted(got.items()))))
    check(namespace_labels(rendered, 'lasuite-rhbk-project').get('lasuite.startx.fr/platform') == 'prod', 'the platform namespace keeps its label lasuite.startx.fr/platform')
check('{{' not in open(rendered).read(), 'no template left in the rendered root')

# a typo in a variable renders an empty string without any error (auth. instead of auth.example.com): look for it twice
declared = set(yaml.safe_load(open(aoa))['application']['vars'])
used = set(re.findall(r'\.vars\.([A-Za-z0-9_]+)', open(aoa).read()))
check(used <= declared, 'every .vars.<name> used in values-aoa-lasuite.yaml is a key of application.vars%s' % (' (unknown: %s)' % ' '.join(sorted(used - declared)) if used - declared else ''))
empty = []


def walk(x, where):
    if isinstance(x, dict):
        for k, v in x.items():
            walk(v, where + '/' + str(k))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk(v, where + '/%d' % i)
    if isinstance(x, str) and where.rsplit('/', 1)[-1] in ('hostname', 'namespace', 'domain', 'name', 'endpoint', 'technicalDomain') and (x.strip() == '' or x.endswith('.') or x.startswith('.')):
        empty.append('%s=%r' % (where, x))


for a in apps:
    walk(a['spec']['destination'], a['metadata']['name'] + '/destination')
    walk(yaml.safe_load(a['spec']['source']['helm']['values']), a['metadata']['name'])
walk(projects[0]['spec']['destinations'], 'AppProject/destinations')
check(not empty, 'no rendered hostname, namespace, domain or name is empty or ends with a dot%s' % (' (%s)' % '; '.join(empty[:3]) if empty else ''))

waves = [int(a['metadata']['annotations']['argocd.argoproj.io/sync-wave']) for a in apps]
check(len(set(waves)) == len(waves), 'every Application has its own wave (%s)' % ' '.join(str(w) for w in sorted(waves)))
fin_ok = all(('resources-finalizer.argocd.argoproj.io' in (a['metadata'].get('finalizers') or [])) == (not a['metadata']['name'].endswith('-project')) for a in apps)
check(fin_ok, 'the -project Applications have no finalizer, the others have one')
bad_name = [n for n in by if re.search(r'(^|-)(docs|drive|messages|filescanner)(-|$)', n.replace('lasuite-', '', 1)) and not n.endswith(('-app', '-project', '-operator'))]
check(not bad_name, 'no Application is named after an app (docs, drive, messages, filescanner)')

def renders_operator_group(a):
    """An Application renders an OperatorGroup when it turns on `operator` of a chart whose `operator` dependency is the OLM operator chart."""
    if not (yaml.safe_load(a['spec']['source']['helm']['values']).get('operator') or {}).get('enabled'):
        return False
    meta = yaml.safe_load(open(os.path.join(root, 'charts', a['spec']['source']['chart'], 'Chart.yaml')))
    return any(d.get('name') == 'operator' and d.get('alias', 'operator') == 'operator' for d in meta.get('dependencies') or [])


og_apps = sorted(a['metadata']['name'] for a in apps if renders_operator_group(a))
og_ok = bool(og_apps) and all(any(i.get('kind') == 'OperatorGroup' and '/metadata/annotations/olm.providedAPIs' in i.get('jsonPointers', []) for i in (by[n]['spec'].get('ignoreDifferences') or []))
                              and 'RespectIgnoreDifferences=true' in by[n]['spec']['syncPolicy']['syncOptions'] for n in og_apps)
check(og_ok, 'the Applications that render an OperatorGroup (%s) ignore olm.providedAPIs and respect it (OLM rewrites it, selfHeal is on)' % ' '.join(og_apps))
exact = all(re.fullmatch(r'\d+\.\d+\.\d+', a['spec']['source']['targetRevision']) and a['spec']['source'].get('chart') and 'path' not in a['spec']['source'] for a in apps)
check(exact, 'every Application is a Helm repository source at an exact version')


def switches(chart):
    v = yaml.safe_load(open(os.path.join(root, 'charts', chart, 'values.yaml')))
    return sorted(k for k, x in v.items() if isinstance(x, dict) and isinstance(x.get('enabled'), bool))


missing = []
for a in apps:
    chart = a['spec']['source']['chart']
    vals = yaml.safe_load(a['spec']['source']['helm']['values'])
    for s in switches(chart):
        if not isinstance(vals.get(s), dict) or not isinstance(vals[s].get('enabled'), bool):
            missing.append('%s: %s' % (a['metadata']['name'], s))
check(not missing, 'every Application sets every switch of its chart explicitly %s' % (missing[:3] or ''))

gitops = yaml.safe_load(open(os.path.join(root, 'charts/cluster-argocd/values-lasuite-gitops.yaml')))
example = yaml.safe_load(open(os.path.join(root, 'charts/cluster-lasuite/examples/argocd-health.yaml')))
check(gitops['argocd']['resourceHealthChecks'] == example['spec']['resourceHealthChecks'], 'the health checks of values-lasuite-gitops.yaml are the ones of examples/argocd-health.yaml')
check(gitops['argocd']['resourceTrackingMethod'] == example['spec']['resourceTrackingMethod'] == 'annotation', 'both files set annotation tracking')
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
