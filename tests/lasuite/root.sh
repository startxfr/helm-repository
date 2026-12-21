#!/usr/bin/env bash
# Tests (helm and python3 with PyYAML, no cluster, no network) of the root of La Suite numerique, charts/cluster-argocd/values-aoa-lasuite.yaml
# and of values-lasuite-gitops.yaml:
#   - the root renders the AppProject lasuite and the Applications, all in openshift-gitops, and nothing else;
#   - application.vars given as a values object (what lsn-socle does) reaches the destination namespaces and the values of the Applications;
#   - the three namespaces the root creates (opensearch-operator, the platform and the Suite namespaces) carry the label
#     argocd.argoproj.io/managed-by, with the value of application.vars.argocdNamespace, and the platform namespace keeps its platform label;
#   - every Application is a Helm repository source at an exact version, the -project ones have no finalizer, the other ones have one,
#     and the Application sets every switch of its chart explicitly (an omitted switch causes a SharedResourceWarning);
#   - the health checks of values-lasuite-gitops.yaml are the ones of charts/cluster-lasuite/examples/argocd-health.yaml;
#   - the enrolment of the namespaces for lsn-operator v0.11 (ADR-0028): the RoleBinding lsn-operator-tenant of the platform and of the Suite
#     namespaces (the in-repository charts are rendered with the values of the Applications), the labels, the AppProject, the fixed operator namespace,
#     the guard of the variables (empty, equal or invalid values make the render fail), and that no Application renders the tenant role
#     or another binding of the operator ServiceAccount.
# LASUITE_PINNED_DIR (optional, needs the five packages of the pins, see the test below) renders every Application from the packages that the pins name, after checking their digest.
# Without it the pinned packages are NOT verified (the test says so, and fails when CI is set). This test is not run by a CI job of the repository: run it by hand, with
# LASUITE_PINNED_DIR, before a release. The digest check is a test time check: Argo CD pins a version, not a digest.
# A CI run (CI set) without helm FAILS. # A subchart that is missing makes the test FAIL, it is never a skip: run `helm dependency build` on charts/cluster-argocd, cluster-rhbk,
# cluster-lasuite, cluster-certmanager, cluster-cloudnativedb and cluster-opensearch first (the chart of every Application is rendered).
# Usage: tests/lasuite/root.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# LASUITE_PRINT_DIGESTS=1 prints the table of the frozen entries (templates/_lasuite.tpl, cluster-argocd.lasuiteValues) for values-aoa-lasuite.yaml and exits: it needs no helm
# and runs before any render, so it works when the table is stale (that is when it is needed)
if [[ -n "${LASUITE_PRINT_DIGESTS:-}" ]]; then
  exec python3 -I - "$ROOT/charts/cluster-argocd/values-aoa-lasuite.yaml" <<'PYTABLE'
import hashlib, json, sys
import yaml
d = yaml.safe_load(open(sys.argv[1])) or {}
rows = {}
for a in ((d.get('application') or {}).get('list') or []):
    if isinstance(a, dict):
        j = json.dumps({k: v for k, v in a.items() if k != 'namespace'}, sort_keys=True, separators=(',', ':'), ensure_ascii=False)
        for ch, esc in (('<', '\\u003c'), ('>', '\\u003e'), ('&', '\\u0026'), ('\u2028', '\\u2028'), ('\u2029', '\\u2029')):
            j = j.replace(ch, esc)
        rows[str(a.get('name', ''))] = hashlib.sha256(j.encode()).hexdigest()
print(yaml.safe_dump(rows, default_flow_style=False, width=1000000, sort_keys=False).rstrip('\n'))
PYTABLE
fi
if ! command -v helm >/dev/null 2>&1; then
  # a CI run (CI set) without helm is a failure, never a pass
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
ARGOCD=$ROOT/charts/cluster-argocd
for c in cluster-argocd cluster-rhbk cluster-lasuite cluster-certmanager cluster-cloudnativedb cluster-opensearch; do
  ls "$ROOT/charts/$c/charts/"project-*.tgz >/dev/null 2>&1 || { echo "FAIL the subcharts of charts/$c are missing: run helm dependency build charts/$c"; exit 1; }
done
# helm 3.12 fails in tpl on the templated strings of the root: the test needs helm 3.14 or newer
hv=$(helm version --template '{{.Version}}' 2>/dev/null | sed 's/^v//')
if [[ -z "$hv" || "$(printf '%s\n3.14.0\n' "$hv" | sort -V | head -1)" != "3.14.0" ]]; then
  echo "FAIL the test needs helm 3.14.0 or newer, found: ${hv:-none}"; exit 1
fi
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cat > "$W/vars.yaml" <<'E'
application:
  vars:
    domain: apps.corp.test
    platformNamespace: lasuite-prod
    suiteNamespace: lasuite-prod-suite
    platformName: prod
    s3SecretName: prod-s3
    s3Endpoint: https://s3.corp.test
    cnpgSource: community-operators
E
helm template lasuite "$ARGOCD" -f "$ARGOCD/values-aoa-lasuite.yaml" -f "$W/vars.yaml" > "$W/root.yaml" 2> "$W/err" || { echo "FAIL the root does not render: $(head -3 "$W/err")"; exit 1; }
# argocdNamespace must be the namespace of the Applications and of the AppProject (the guard refuses anything else): the same file with
# openshift-gitops replaced by my-gitops everywhere
sed 's/openshift-gitops/my-gitops/g' "$ARGOCD/values-aoa-lasuite.yaml" > "$W/aoa-gitops.yaml"
helm template lasuite "$ARGOCD" -f "$W/aoa-gitops.yaml" -f "$W/vars.yaml" --set application.vars.argocdNamespace=my-gitops > "$W/root-gitops.yaml" 2> "$W/err" || { echo "FAIL the root does not render with argocdNamespace: $(head -3 "$W/err")"; exit 1; }
helm template lasuite "$ARGOCD" -f "$ARGOCD/values-aoa-lasuite.yaml" -f "$W/vars.yaml" --set application.vars.platformNamespace=lasuite-other --set application.vars.suiteNamespace=lasuite-other-suite > "$W/root-op.yaml" 2> "$W/err" || { echo "FAIL the root does not render with operatorNamespace: $(head -3 "$W/err")"; exit 1; }
python3 -I - "$ROOT" "$W/root.yaml" "$ARGOCD/values-aoa-lasuite.yaml" "$W/root-gitops.yaml" "$W/root-op.yaml" "$W/vars.yaml" "$W/aoa-gitops.yaml" <<'PY'
import hashlib, json, os, re, shutil, sys
import yaml

root, rendered, aoa, rendered_gitops, rendered_op, vars_file, aoa_gitops = sys.argv[1:8]


def entry_digest(a):
    """sha256 of the JSON of an entry as Helm's toJson writes it (keys sorted, and < > & U+2028 U+2029 escaped like encoding/json does)"""
    j = json.dumps({k: v for k, v in a.items() if k != 'namespace'}, sort_keys=True, separators=(',', ':'), ensure_ascii=False)
    for ch, esc in (('<', '\\u003c'), ('>', '\\u003e'), ('&', '\\u0026'), ('\u2028', '\\u2028'), ('\u2029', '\\u2029')):
        j = j.replace(ch, esc)
    return hashlib.sha256(j.encode()).hexdigest()


def digest_table(values_path):
    """name: sha256 of the whole entry, for every Application of a values file (the table that templates/_lasuite.tpl freezes; safe_dump quotes any name)"""
    d = yaml.safe_load(open(values_path)) or {}
    rows = {}
    for a in ((d.get('application') or {}).get('list') or []):
        if isinstance(a, dict):
            rows[str(a.get('name', ''))] = entry_digest(a)
    return yaml.safe_dump(rows, default_flow_style=False, width=1000000, sort_keys=False).rstrip('\n')


class StrictLoader(yaml.SafeLoader):
    """SafeLoader that refuses a duplicate key (PyYAML keeps the last one, yaml.v3 and yamllint refuse the file)"""


def _no_dup(loader, node, deep=False):
    seen = set()
    for k, _ in node.value:
        key = loader.construct_object(k, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(None, None, 'duplicate key %r' % (key,), k.start_mark)
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep)


StrictLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _no_dup)
strict = lambda text: yaml.load(text, Loader=StrictLoader)
by_op = lambda n: {d['metadata']['name']: d for d in yaml.safe_load_all(open(rendered_op)) if d and d['kind'] == 'Application'}[n]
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
_raw = open(rendered).read()
check(_raw.count('    retry:') == 15 and all(_raw.index('    retry:', i) < _raw.index('    syncOptions:', i) for i in [m.start() for m in re.finditer('    automated:', _raw)]),
      'the syncPolicy of the Applications is rendered as the parsed object (keys in order: automated, retry, syncOptions), not as the raw string')
check(_raw.count('  ignoreDifferences:') >= 1 and all(_raw.index('jsonPointers:', i) < _raw.index('kind:', i) for i in [m.start() for m in re.finditer('  ignoreDifferences:\n    - group: operators.coreos.com', _raw)]),
      'the ignoreDifferences of the Applications are rendered as the parsed object (keys in order: group, jsonPointers, kind), not as the raw string')
check(all(set(d['spec']['source']['helm']) == {'values'} and 'sources' not in d['spec'] and set(d['spec']) <= {'destination', 'info', 'project', 'source', 'syncPolicy', 'ignoreDifferences'} for d in apps),
      'every rendered Application has one source with the helm key values only, and no key of its spec besides destination, info, project, source, syncPolicy and ignoreDifferences')
check(all(set((d['spec'].get('syncPolicy') or {})) <= {'automated', 'syncOptions', 'retry'} and 'FailOnSharedResource=true' in d['spec']['syncPolicy']['syncOptions'] and 'CreateNamespace=false' in d['spec']['syncPolicy']['syncOptions'] for d in apps),
      'every rendered Application has the sync options CreateNamespace=false and FailOnSharedResource=true and no other syncPolicy key than automated, syncOptions and retry')
check([r.get('groups') for r in projects[0]['spec']['roles']] == [['system:cluster-admins']] and [r['name'] for r in projects[0]['spec']['roles']] == ['admin'],
      'the rendered AppProject has the one role admin and its groups are exactly [system:cluster-admins] (the group admin cannot come back unnoticed)')
STABLE_URL = 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable'
INCLUSTER = 'https://kubernetes.default.svc'
spec0 = projects[0]['spec']
check(spec0['sourceRepos'] == [STABLE_URL], 'the rendered AppProject has the stable index as its only source (literal)')
check(spec0['roles'] == [{'name': 'admin', 'description': 'All privileges to the group system:cluster-admins in the project',
                          'policies': ['p, proj:lasuite:admin, *, *, */*, allow', 'g, system:cluster-admins, role:admin'], 'groups': ['system:cluster-admins']}],
      'the rendered AppProject has exactly the role admin, its two policies and the group system:cluster-admins (literals)')
check(spec0['clusterResourceWhitelist'] == [{'group': '', 'kind': 'Namespace'}, {'group': 'security.openshift.io', 'kind': 'SecurityContextConstraints'},
                                            {'group': 'rbac.authorization.k8s.io', 'kind': 'ClusterRole'}, {'group': 'rbac.authorization.k8s.io', 'kind': 'ClusterRoleBinding'},
                                            {'group': 'apiextensions.k8s.io', 'kind': 'CustomResourceDefinition'}, {'group': 'admissionregistration.k8s.io', 'kind': 'ValidatingWebhookConfiguration'},
                                            {'group': 'lasuite.startx.fr', 'kind': 'SuitePlatform'}], 'the rendered AppProject has exactly the seven cluster kinds of the root (literals)')
check(sorted(spec0) == ['clusterResourceWhitelist', 'description', 'destinations', 'roles', 'sourceRepos'], 'the rendered AppProject has no other field (no namespaceResourceWhitelist, sourceNamespaces...)')
check(spec0['destinations'] == [{'namespace': n, 'server': INCLUSTER} for n in ['rhcertmanager-operator', 'default-cloudnativedb', 'opensearch-operator', 'openshift-cluster-node-tuning-operator', 'openshift-marketplace', 'lasuite-operator', 'lasuite-prod', 'lasuite-prod-suite']],
      'E1d: the rendered AppProject has exactly these eight destinations on the cluster of the instance: the six of the chart, then the two namespaces of application.vars')
dests = {d['namespace'] for d in projects[0]['spec']['destinations']}
check(len(projects[0]['spec']['destinations']) == 8 and not any('*' in x or '{{' in x for x in dests), 'E1d: the AppProject destinations hold no pattern, no template and no duplicate')
by = {a['metadata']['name']: a for a in apps}
dups = []
for a in apps:
    try:
        strict(a['spec']['source']['helm']['values'])
    except yaml.YAMLError as e:
        dups.append('%s: %s' % (a['metadata']['name'], str(e).splitlines()[0]))
check(not dups, 'no values string of an Application has a duplicate key%s' % (' (%s)' % '; '.join(dups[:3]) if dups else ''))
if dups:
    print('summary: %d passed, %d failed' % (PASS, FAIL))
    sys.exit(1)
EXPECTED = ['lasuite-certmanager-project', 'lasuite-certmanager-operator', 'lasuite-cloudnativedb-project', 'lasuite-cloudnativedb-operator',
            'lasuite-opensearch-project', 'lasuite-opensearch-operator', 'lasuite-opensearch-app', 'lasuite-project', 'lasuite-operator',
            'lasuite-rhbk-project', 'lasuite-rhbk-operator', 'lasuite-opensearch-bindings-app', 'lasuite-platform-app', 'lasuite-suite-project', 'lasuite-suite-app']
missing_apps = [n for n in EXPECTED if n not in by]
check(not missing_apps, 'the 15 Applications of the table are all there%s' % (' (missing: %s)' % ' '.join(missing_apps) if missing_apps else ''))


def values_of(name):
    return strict(by[name]['spec']['source']['helm']['values']) if name in by else None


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
        v = (strict(apps_[name]['spec']['source']['helm']['values']).get('project') or {}).get('project') or {}
        raw = v.get('additionalLabels') or ''
        return (strict(raw) if isinstance(raw, str) else raw) or {}

    for path, gitops_ns in ((rendered, 'openshift-gitops'), (rendered_gitops, 'my-gitops')):
        got = {n: namespace_labels(path, n).get(LABEL) for n in ('lasuite-opensearch-project', 'lasuite-rhbk-project', 'lasuite-suite-project')}
        check(set(got.values()) == {gitops_ns}, 'the three namespaces carry %s: %s, as a string (%s)' % (LABEL, gitops_ns, ' '.join('%s=%s' % kv for kv in sorted(got.items()))))
    check(all(d['metadata'].get('namespace') == 'my-gitops' for d in yaml.safe_load_all(open(rendered_gitops)) if d), 'with argocdNamespace my-gitops every object of the root is in my-gitops')
    check(namespace_labels(rendered, 'lasuite-rhbk-project').get('lasuite.startx.fr/platform') == 'prod', 'the platform namespace keeps its label lasuite.startx.fr/platform')
check('{{' not in open(rendered).read(), 'no template left in the rendered root')

# a typo in a variable renders an empty string without any error (auth. instead of auth.example.com): look for it twice
declared = set(yaml.safe_load(open(aoa))['application']['vars'])
used = set(re.findall(r'\.vars\.([A-Za-z0-9_]+)', open(aoa).read()))
NO_DEFAULT = {'s3Endpoint'}  # required with no default in the file: the guard refuses a root that does not set it
check(used - NO_DEFAULT <= declared and not (declared & NO_DEFAULT), 'every .vars.<name> used in values-aoa-lasuite.yaml is a key of application.vars, but the variables that have no default (%s)%s' % (' '.join(sorted(NO_DEFAULT)), (' (unknown: %s)' % ' '.join(sorted(used - declared - NO_DEFAULT))) if used - declared - NO_DEFAULT else ''))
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
STABLE = 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable'
check(all(a['spec']['source']['repoURL'] == STABLE for a in apps), 'every Application reads the stable index of the repository (%s)' % STABLE)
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

# --- enrolment of the namespaces (ADR-0028) ---
import subprocess, tempfile

TENANT = 'lsn-operator-tenant'
SA = 'lsn-operator-controller-manager'
APPS_BY_NAME = lambda path: {d['metadata']['name']: d for d in yaml.safe_load_all(open(path)) if d and d['kind'] == 'Application'}


def render_app(app_name, path):
    """helm template of the in-repository chart of an Application, with the values of that Application"""
    a = APPS_BY_NAME(path)[app_name]
    with tempfile.NamedTemporaryFile('w', suffix='.yaml', dir=os.path.dirname(vars_file), delete=False) as f:
        f.write(a['spec']['source']['helm']['values'])
    try:
        r = subprocess.run(['helm', 'template', 'x', os.path.join(root, 'charts', a['spec']['source']['chart']), '-f', f.name], capture_output=True, text=True)
    finally:
        os.unlink(f.name)
    return r, [d for d in yaml.safe_load_all(r.stdout) if d] if r.returncode == 0 else []


def labels_of(ns_doc):
    return (ns_doc.get('metadata') or {}).get('labels') or {}


for path, op_ns in ((rendered, 'lasuite-operator'),):
    tag = '(operator namespace %s)' % op_ns
    plat_ns, suite_ns = 'lasuite-prod', 'lasuite-prod-suite'
    res = {}
    for name, ns in (('lasuite-rhbk-project', plat_ns), ('lasuite-suite-project', suite_ns)):
        r, objs = render_app(name, path)
        check(r.returncode == 0, '%s renders its chart %s%s' % (name, tag, '' if r.returncode == 0 else ': ' + r.stderr[:200]))
        res[name] = (ns, objs)
    for name, (ns, objs) in res.items():
        kinds = [o['kind'] for o in objs]
        rbs = [o for o in objs if o['kind'] == 'RoleBinding']
        check(not any(k in ('ClusterRoleBinding', 'ClusterRole', 'Role') for k in kinds), '%s renders no ClusterRoleBinding, ClusterRole or Role %s' % (name, tag))
        # Prune=false comes from rbac.additionalAnnotations, which is chart wide: it stays limited to the operator binding because there is exactly one
        ok = len(rbs) == 1 and rbs[0]['metadata']['name'] == TENANT and rbs[0]['metadata'].get('namespace') == ns
        check(ok, '%s renders exactly one RoleBinding %s, in %s %s' % (name, TENANT, ns, tag))
        if ok:
            rb = rbs[0]
            check(rb['roleRef'] == {'apiGroup': 'rbac.authorization.k8s.io', 'kind': 'ClusterRole', 'name': TENANT}
                  , '%s: the RoleBinding binds the ClusterRole %s only (no admin, edit, view or cluster-admin) %s' % (name, TENANT, tag))
            check(rb['subjects'] == [{'kind': 'ServiceAccount', 'name': SA, 'namespace': op_ns}],
                  '%s: the RoleBinding has one subject, the ServiceAccount %s of %s %s' % (name, SA, op_ns, tag))
            sub_ns = rb['subjects'][0].get('namespace') if rb.get('subjects') else None
            check(bool(sub_ns) and sub_ns != rb['metadata'].get('namespace'),
                  '%s: the subject namespace is never empty and never the namespace of the binding itself %s' % (name, tag))
            check((rb['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false', '%s: the RoleBinding carries Prune=false %s' % (name, tag))
    nss = {n: [o for o in objs if o['kind'] == 'Namespace'] for n, (_, objs) in res.items()}
    plat = nss['lasuite-rhbk-project'][0] if nss['lasuite-rhbk-project'] else {}
    suite = nss['lasuite-suite-project'][0] if nss['lasuite-suite-project'] else {}
    TENANT_OF, PLATFORM = 'lasuite.startx.fr/tenant-of', 'lasuite.startx.fr/platform'
    check(plat.get('metadata', {}).get('name') == plat_ns and suite.get('metadata', {}).get('name') == suite_ns, 'the two namespaces are the platform and the Suite namespaces of the vars %s' % tag)
    check(labels_of(suite).get(TENANT_OF) == 'prod' and PLATFORM not in labels_of(suite), 'the Suite namespace carries tenant-of: prod and no platform label %s' % tag)
    check(labels_of(plat).get(PLATFORM) == 'prod' and TENANT_OF not in labels_of(plat), 'the platform namespace carries the platform label and never tenant-of %s' % tag)
    check(all((n.get('metadata', {}).get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false,Delete=false' for n in (plat, suite)),
          'the platform and the Suite namespaces carry Prune=false and Delete=false: deleting an Application never deletes them (and the data they hold) %s' % tag)

def leaks_in(found):
    """(Application, kind, name) of every Secret and of every object that carries an expose-* annotation (a registry password put there by the project subchart before 21.3.475)"""
    return [(n, o['kind'], (o.get('metadata') or {}).get('name')) for n, o in found
            if o['kind'] == 'Secret' or any(str(k).startswith('template.openshift.io/expose-') for k in ((o.get('metadata') or {}).get('annotations') or {}))]


# The packages that the pins name (served by the repository) are not the in-repository charts. When LASUITE_PINNED_DIR names a directory with the five
# <chart>-<version>.tgz of the pins (curl the url of the entry of the index of the repository), each package is copied, and the sha256 of the COPY is compared FIRST with the
# digest of its entry in https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable/index.yaml (the index that the Applications read; written below, from the committed docs/repos/stable/index.yaml):
# a package that does not match is never given to helm. Then every Application is rendered from the copy (no Secret, no expose-* annotation) and the two enrolment
# Applications must give the same RoleBinding and labels as the in-repository charts. Unset, the pinned packages are NOT verified (the test says so, and fails when CI is set; no CI job runs this test)
PINNED_SHA256 = {
    'cluster-certmanager-21.3.418.tgz': '71306316f2e696c849de8f7628cf50cd5edbc8dc67c9c4474e3aa6ce254a3f4c',
    'cluster-cloudnativedb-21.3.418.tgz': 'cbd8327d5b9a4670719b64bbb16a8a95648434758e98512666925965650a2d99',
    'cluster-lasuite-21.3.474.tgz': 'fa00b6939083d1af9c91e9954dede49ef3ab5e20532527291f8e7b6742e671cb',
    'cluster-opensearch-21.3.471.tgz': '69ab99e56cfc77a1169eacc40464fa04d03fd09f302a733f9323eab97579f0b5',
    'cluster-rhbk-21.3.418.tgz': '1a19b099dc304d7e1f21461792e3ad77c5c7e83b2001aaf0351116fbff4bc477',
}
# The digests above are tied to the index committed in this repository (docs/repos/stable/index.yaml, the copy of the index that the Applications read), and the pins of the
# root are exactly these five packages: a digest edited here without the index, a pin moved without a digest, or an entry that left the index, fails the test (no package needed)
_idx_text = open(os.path.join(root, 'docs/repos/stable/index.yaml')).read()
_idx = yaml.load(_idx_text, Loader=getattr(yaml, 'CSafeLoader', yaml.SafeLoader))
for _fname, _sha in sorted(PINNED_SHA256.items()):
    _m = re.match(r'^(.*)-([0-9]+\.[0-9]+\.[0-9]+)\.tgz$', _fname)
    _ent = [e for e in ((_idx.get('entries') or {}).get(_m.group(1)) or []) if e.get('version') == _m.group(2)]
    check(len(_ent) == 1 and _ent[0].get('digest') == _sha and _ent[0].get('urls') == [STABLE_URL + '/' + _fname] and _idx_text.count('\n  %s:\n' % _m.group(1)) == 1 and _idx_text.count('\n    version: %s\n' % _m.group(2)) >= 1,
          'the digest of %s written in this test is the one of the index docs/repos/stable/index.yaml (and its url is the stable bucket)' % _fname)
_pins = sorted('%s-%s.tgz' % (a['source']['chart'], a['source']['rev']) for a in yaml.safe_load(open(aoa))['application']['list'])
check(sorted(set(_pins)) == sorted(PINNED_SHA256), 'the pins of the Applications of the file are exactly the five packages whose digest is written in this test (%s)' % ' '.join(sorted(set(_pins))))
def run_pinned(pdir, quiet=False):
    """Verify, then render, the packages of the pins found in pdir. Returns the file names that were rendered. A package is copied to a private directory,
    hashed THERE and rendered from that copy (no gap between the check and the use); one whose sha256 is not the digest of the index is never given to helm."""
    import hashlib, shutil
    chk = (lambda ok, msg: None) if quiet else check
    wanted = sorted({'%s-%s.tgz' % (a['spec']['source']['chart'], a['spec']['source']['targetRevision']) for a in apps})
    chk(wanted == sorted(PINNED_SHA256), 'the root pins exactly the five packages whose digest is written in this test (%s)' % ' '.join(wanted))
    work = tempfile.mkdtemp(dir=os.path.dirname(vars_file))
    rendered_names, pinned_found = [], []
    try:
        copies = {}
        for fname in wanted:
            src_pkg = os.path.join(pdir, fname)
            if os.path.isfile(src_pkg):
                shutil.copyfile(src_pkg, os.path.join(work, fname))
                copies[fname] = os.path.join(work, fname)
            have = hashlib.sha256(open(copies[fname], 'rb').read()).hexdigest() if fname in copies else None
            ok = have is not None and have == PINNED_SHA256.get(fname)
            chk(ok, 'pinned package %s is in LASUITE_PINNED_DIR and its sha256 is the digest of the index (%s)' % (fname, (have or 'missing')[:16]))
            if not ok:
                copies.pop(fname, None)
        for a in apps:
            src = a['spec']['source']
            fname = '%s-%s.tgz' % (src['chart'], src['targetRevision'])
            if fname not in copies:
                continue
            name = a['metadata']['name']
            with tempfile.NamedTemporaryFile('w', suffix='.yaml', dir=os.path.dirname(vars_file), delete=False) as f:
                f.write(a['spec']['source']['helm']['values'])
            try:
                r = subprocess.run(['helm', 'template', 'x', copies[fname], '-f', f.name], capture_output=True, text=True)
            finally:
                os.unlink(f.name)
            if fname not in rendered_names:
                rendered_names.append(fname)
            objs = [d for d in yaml.safe_load_all(r.stdout) if d] if r.returncode == 0 else []
            chk(r.returncode == 0, 'pinned %s renders for %s' % (fname, name))
            pinned_found += [(name, o) for o in objs]
            for n_, ns, label in (('lasuite-rhbk-project', 'lasuite-prod', 'lasuite.startx.fr/platform'), ('lasuite-suite-project', 'lasuite-prod-suite', 'lasuite.startx.fr/tenant-of')):
                if name != n_:
                    continue
                rbs = [o for o in objs if o['kind'] == 'RoleBinding']
                nss = [o for o in objs if o['kind'] == 'Namespace']
                good = (len(rbs) == 1 and rbs[0]['metadata']['name'] == TENANT and rbs[0]['metadata'].get('namespace') == ns
                        and rbs[0]['roleRef'] == {'apiGroup': 'rbac.authorization.k8s.io', 'kind': 'ClusterRole', 'name': TENANT}
                        and rbs[0]['subjects'] == [{'kind': 'ServiceAccount', 'name': SA, 'namespace': 'lasuite-operator'}]
                        and (rbs[0]['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false')
                chk(good, 'pinned %s renders exactly one RoleBinding %s in %s, with the roleRef, the subject and Prune=false of the in-repository chart' % (fname, TENANT, ns))
                other = 'lasuite.startx.fr/tenant-of' if label == 'lasuite.startx.fr/platform' else 'lasuite.startx.fr/platform'
                chk(len(nss) == 1 and labels_of(nss[0]).get(label) == 'prod' and other not in labels_of(nss[0]), 'pinned %s: the namespace carries %s only' % (fname, label))
        chk(not leaks_in(pinned_found), 'no pinned package renders a Secret or an expose-* annotation for the Applications of the root %s' % (leaks_in(pinned_found)[:3] or ''))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return rendered_names


def missing_pins(pdir):
    """the packages of the pins that are not a file of pdir (the second pass copies and reads them: a missing one must be a FAIL, never a traceback)"""
    return sorted(f for f in PINNED_SHA256 if not os.path.isfile(os.path.join(pdir, f)))


pinned_dir = os.environ.get('LASUITE_PINNED_DIR', '')
if pinned_dir:
    run_pinned(pinned_dir)
    _gone = missing_pins(pinned_dir)
    check(not _gone, 'the five packages of the pins are files of LASUITE_PINNED_DIR (missing: %s)' % (' '.join(_gone) or 'none'))
    # the digest is checked before helm sees a package: one byte changed in a copy of a package, and that package is never rendered
    # (needs the five files: with one missing, the check above is the FAIL and this pass is not run)
    import shutil, hashlib
    if not _gone:
        tmp_pins = tempfile.mkdtemp(dir=os.path.dirname(vars_file))
        try:
            for fname in PINNED_SHA256:
                shutil.copyfile(os.path.join(pinned_dir, fname), os.path.join(tmp_pins, fname))
            bad = os.path.join(tmp_pins, 'cluster-opensearch-21.3.471.tgz')
            data = bytearray(open(bad, 'rb').read())
            data[len(data) // 2] ^= 1
            open(bad, 'wb').write(bytes(data))
            got = run_pinned(tmp_pins, quiet=True)
            valid = sorted(f for f in PINNED_SHA256 if f != 'cluster-opensearch-21.3.471.tgz' and hashlib.sha256(open(os.path.join(pinned_dir, f), 'rb').read()).hexdigest() == PINNED_SHA256[f])
            check('cluster-opensearch-21.3.471.tgz' not in got and sorted(got) == valid and len(valid) == 4, 'a package changed by one byte is never rendered, the valid others are (%s)' % ' '.join(got))
        finally:
            shutil.rmtree(tmp_pins, ignore_errors=True)
    # the guard of the missing packages is itself tested: a directory with four of the five packages is reported, one with the five is not
    _four = tempfile.mkdtemp(dir=os.path.dirname(vars_file))
    try:
        for _f in sorted(PINNED_SHA256)[1:]:
            if os.path.isfile(os.path.join(pinned_dir, _f)):
                shutil.copyfile(os.path.join(pinned_dir, _f), os.path.join(_four, _f))
        check(missing_pins(_four) == [sorted(PINNED_SHA256)[0]], 'a LASUITE_PINNED_DIR with a package missing is reported by name (a FAIL, not a traceback)')
        check(missing_pins(os.path.join(_four, 'none')) == sorted(PINNED_SHA256), 'a LASUITE_PINNED_DIR that does not exist reports the five packages as missing')
    finally:
        shutil.rmtree(_four, ignore_errors=True)
else:
    msg = 'pinned packages NOT verified (LASUITE_PINNED_DIR is not set): run it by hand before a release, with the five packages of the pins'
    if os.environ.get('CI'):
        check(False, msg + ' (CI is set)')
    else:
        print('note ' + msg)

for n, ns in (('lasuite-certmanager-project', 'rhcertmanager-operator'), ('lasuite-cloudnativedb-project', 'default-cloudnativedb'), ('lasuite-opensearch-project', 'opensearch-operator')):
    r, objs = render_app(n, rendered)
    nss_ = [o for o in objs if o['kind'] == 'Namespace']
    check(r.returncode == 0 and len(nss_) == 1 and nss_[0]['metadata']['name'] == ns
          and (nss_[0]['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false,Delete=false',
          '%s renders the namespace %s with Prune=false and Delete=false' % (n, ns))
# the operator namespace is created by lasuite-project and never pruned: it holds the ServiceAccount that the two RoleBindings name
r, objs = render_app('lasuite-project', rendered)
op_nss = [o for o in objs if o['kind'] == 'Namespace']
check(r.returncode == 0 and len(op_nss) == 1 and op_nss[0]['metadata']['name'] == 'lasuite-operator'
      and (op_nss[0]['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false,Delete=false',
      'lasuite-project renders the operator namespace with Prune=false and Delete=false')

# the Applications of the root can only carry their values: another helm source key (parameters, valuesObject, valueFiles, fileParameters) would
# override the subject or the roleRef of a binding without the checks above seeing it
bad_keys = sorted('%s:%s' % (a['metadata']['name'], k) for a in apps for k in (a['spec']['source'].get('helm') or {}) if k != 'values')
check(not bad_keys, 'every Application sets only helm.values, no parameters, valuesObject or valueFiles%s' % (' (found: %s)' % ' '.join(bad_keys[:4]) if bad_keys else ''))
no_shared = [a['metadata']['name'] for a in apps if 'FailOnSharedResource=true' not in a['spec']['syncPolicy']['syncOptions']]
check(not no_shared and len(apps) == 15, 'every one of the 15 Applications fails on a shared resource (FailOnSharedResource=true)%s' % (' (not: %s)' % ' '.join(no_shared) if no_shared else ''))
POD_SECURITY = ['.metadata.labels."pod-security.kubernetes.io/enforce"', '.metadata.labels."pod-security.kubernetes.io/audit"', '.metadata.labels."pod-security.kubernetes.io/warn"',
                '.metadata.annotations."lsn.startx.fr/pod-security-set-by"']
check(by['lasuite-suite-project']['spec'].get('ignoreDifferences') == [{'kind': 'Namespace', 'jqPathExpressions': POD_SECURITY}],
      'lasuite-suite-project ignores exactly the four Pod Security keys of its Namespace, nothing else')
check(not any(i.get('kind') == 'Namespace' for i in by['lasuite-rhbk-project']['spec'].get('ignoreDifferences') or []), 'lasuite-rhbk-project ignores no difference on a Namespace')
for n in ('lasuite-rhbk-project', 'lasuite-suite-project'):
    kinds = {i.get('kind') for i in (by[n]['spec'].get('ignoreDifferences') or [])}
    check(not (kinds & {'RoleBinding', 'ClusterRoleBinding', 'ClusterRole', 'Role'}), '%s ignores no difference on a RoleBinding or a role' % n)

# nothing else of the root renders the tenant role or binds the operator ServiceAccount: render the chart of every Application
every = []
for a in apps:
    r, objs = render_app(a['metadata']['name'], rendered)
    check(r.returncode == 0, '%s renders its chart for the scan of the roles%s' % (a['metadata']['name'], '' if r.returncode == 0 else ': ' + r.stderr[:160]))
    every += [(a['metadata']['name'], o) for o in objs]
SYN = [('x', {'kind': 'Secret', 'metadata': {'name': 's'}}), ('y', {'kind': 'ServiceAccount', 'metadata': {'name': 'sa', 'annotations': {'template.openshift.io/expose-password': '{.data.x}'}}})]
check(leaks_in(SYN) == [('x', 'Secret', 's'), ('y', 'ServiceAccount', 'sa')], 'the scan sees a Secret and an expose-* annotation (self-test)')
check(not leaks_in(every), 'no Application renders a Secret or an expose-* annotation (the pinned project subchart below 21.3.475 would put registry credentials there if a pull secret were set) %s' % (leaks_in(every)[:3] or ''))


def has_key(x, key):
    if isinstance(x, dict):
        return key in x or any(has_key(v, key) for v in x.values())
    if isinstance(x, list):
        return any(has_key(v, key) for v in x)
    return False


check(has_key({'a': [{'b': {'dockercfg': 1}}]}, 'dockercfg') and not has_key({'a': [{'b': 1}]}, 'dockercfg'), 'the dockercfg scan finds the key at any depth (self-test)')
check(not [a['metadata']['name'] for a in apps if has_key(strict(a['spec']['source']['helm']['values']), 'dockercfg')], 'no Application sets a dockercfg, at any depth')
in_gitops = [(n, o['kind'], o['metadata'].get('name')) for n, o in every if (o.get('metadata') or {}).get('namespace') == 'openshift-gitops']
check(not in_gitops, 'no object of any child is created in openshift-gitops (the AppProject has no destination there) %s' % (in_gitops[:3] or ''))
named = [(n, o['kind'], o['metadata'].get('namespace', '')) for n, o in every if (o.get('metadata') or {}).get('name') == TENANT]
check(sorted(named) == [('lasuite-rhbk-project', 'RoleBinding', 'lasuite-prod'), ('lasuite-suite-project', 'RoleBinding', 'lasuite-prod-suite')],
      'no Application renders anything else named %s than the two RoleBindings (no ClusterRole, no ClusterRoleBinding: the AppProject whitelist allows them) %s' % (TENANT, named))


def tenant_refs(found):
    """(application, kind, namespace) of every RoleBinding or ClusterRoleBinding whose roleRef is the tenant ClusterRole, whatever its name or subjects"""
    return sorted((n, o['kind'], o['metadata'].get('namespace', '')) for n, o in found
                  if o['kind'] in ('RoleBinding', 'ClusterRoleBinding') and (o.get('roleRef') or {}).get('name') == TENANT)


WANTED = [('lasuite-rhbk-project', 'RoleBinding', 'lasuite-prod'), ('lasuite-suite-project', 'RoleBinding', 'lasuite-prod-suite')]
check(tenant_refs(every) == WANTED, 'no other RoleBinding or ClusterRoleBinding refers to the ClusterRole %s, whatever its name and subjects (found %s)' % (TENANT, tenant_refs(every)))
# the scan itself: an extra binding of the role to everyone, in a namespace or cluster wide, must be seen
extra_rb = {'kind': 'RoleBinding', 'metadata': {'name': 'tenant-everyone', 'namespace': 'lasuite-prod'}, 'roleRef': {'kind': 'ClusterRole', 'name': TENANT},
            'subjects': [{'kind': 'Group', 'name': 'system:authenticated'}]}
extra_crb = {'kind': 'ClusterRoleBinding', 'metadata': {'name': 'tenant-sa'}, 'roleRef': {'kind': 'ClusterRole', 'name': TENANT},
             'subjects': [{'kind': 'Group', 'name': 'system:serviceaccounts'}]}
check(tenant_refs(every + [('lasuite-project', extra_rb)]) != WANTED and tenant_refs(every + [('lasuite-project', extra_crb)]) != WANTED,
      'the scan sees a RoleBinding of the role to system:authenticated and a ClusterRoleBinding of the role to system:serviceaccounts')


def binds_operator(o):
    """a RoleBinding or ClusterRoleBinding that reaches the operator ServiceAccount: as a ServiceAccount, as the User system:serviceaccount:<ns>:<name>, or
    through the groups of all ServiceAccounts"""
    if o['kind'] not in ('RoleBinding', 'ClusterRoleBinding'):
        return False
    for sub in (o.get('subjects') or []):
        name = str(sub.get('name', ''))
        if sub.get('kind') == 'ServiceAccount' and name == SA:
            return True
        if sub.get('kind') == 'User' and re.fullmatch(r'system:serviceaccount:[^:]*:' + re.escape(SA), name):
            return True
        if sub.get('kind') == 'Group' and (name == 'system:serviceaccounts' or name.startswith('system:serviceaccounts:')):
            return True
    return False


for label, sub in (('a ServiceAccount', {'kind': 'ServiceAccount', 'name': SA, 'namespace': 'x'}),
                   ('the User system:serviceaccount:x:<name>', {'kind': 'User', 'name': 'system:serviceaccount:x:' + SA}),
                   ('the group system:serviceaccounts', {'kind': 'Group', 'name': 'system:serviceaccounts'}),
                   ('the group system:serviceaccounts:<ns>', {'kind': 'Group', 'name': 'system:serviceaccounts:lasuite-prod'})):
    check(binds_operator({'kind': 'RoleBinding', 'metadata': {'name': 'x'}, 'subjects': [sub]}), 'the scan of the bindings of the operator ServiceAccount sees it bound as %s' % label)


others = [(n, o['kind'], o['metadata']['name']) for n, o in every if binds_operator(o) and o['metadata'].get('name') != TENANT]
check(not others, 'no other binding of any Application has the ServiceAccount %s as a subject %s' % (SA, others[:3] if others else ''))

# the AppProject: the exact destinations (no wildcard), nothing that would refuse a RoleBinding
prj = projects[0]['spec']
dest = [d['namespace'] for d in prj['destinations']]
EXPECT = ['rhcertmanager-operator', 'default-cloudnativedb', 'opensearch-operator', 'openshift-cluster-node-tuning-operator', 'openshift-marketplace', 'lasuite-operator', 'lasuite-prod', 'lasuite-prod-suite']
check(dest == EXPECT and '*' not in ' '.join(dest), 'E1d: the AppProject destinations are the six exact namespaces of the chart (the operator namespace among them, none in openshift-gitops) and the two namespaces of application.vars, no pattern (%s)' % ' '.join(dest))
check(all(d['server'] == 'https://kubernetes.default.svc' for d in prj['destinations']), 'every destination of the AppProject is the cluster of the instance')
prj_op = [d for d in yaml.safe_load_all(open(rendered_op)) if d and d['kind'] == 'AppProject'][0]['spec']
check([d['namespace'] for d in prj_op['destinations']] == dest[:6] + ['lasuite-other', 'lasuite-other-suite'], 'E1d: the destinations of the AppProject follow application.vars (the --set render): the six of the chart, then its two namespaces')


def allows_rolebinding(p):
    wl = p.get('namespaceResourceWhitelist')
    bl = p.get('namespaceResourceBlacklist') or []
    if wl is not None and not any(i.get('kind') in ('RoleBinding', '*') and i.get('group') in ('rbac.authorization.k8s.io', '*') for i in wl):
        return False
    return not any(i.get('kind') in ('RoleBinding', '*') and i.get('group') in ('rbac.authorization.k8s.io', '*') for i in bl)


check(allows_rolebinding(prj), 'the AppProject allows RoleBinding in its destinations (no namespace resource whitelist that leaves it out, no blacklist that names it)')
vo = yaml.safe_load(by_op('lasuite-operator')['spec']['source']['helm']['values'])
vp = yaml.safe_load(by_op('lasuite-project')['spec']['source']['helm']['values'])
check(vo['operator']['subscription']['namespace'] == 'lasuite-operator' and vo['operator']['operatorGroup']['namespace'] == 'lasuite-operator' and vp['project']['project']['name'] == 'lasuite-operator',
      'the fixed operator namespace lasuite-operator reaches the Subscription, the OperatorGroup and the namespace of the operator')

# the variables are guarded (templates/_lasuite.tpl): each of these renders must FAIL, and the good ones must pass. An empty ServiceAccount namespace in a
# RoleBinding subject means the namespace of the binding itself, and a line break in any variable can end the values block of a helm string and add a key
ARGOCD_CHART = os.path.join(root, 'charts/cluster-argocd')
DECLARED = yaml.safe_load(open(aoa))['application']['vars']
# a real newline, then a key: the payload that adds a valuesObject to the helm string of an Application when a variable is not guarded
PAYLOAD = "\nvaluesObject:\n  injected: true\nvalues: |1\n x"
check('\n' in PAYLOAD and '\\n' not in PAYLOAD, 'the payload of the guard tests holds a real newline')


VALUES_TABLE = re.compile(r'(\{\{- define "cluster-argocd\.lasuiteValues" -\}\}\n)(.*?)(\n\{\{- end -\}\})', re.S)
_charts = {}


def chart_for(values_file):
    """a copy of the chart whose frozen table is the one of values_file: the freeze of the helm text then passes, and the rules behind it are the ones under test (the freeze itself is tested on the real chart, render_real)"""
    table = digest_table(values_file)
    if table not in _charts:
        dst = os.path.join(tempfile.mkdtemp(dir=os.path.dirname(vars_file)), 'cluster-argocd')
        shutil.copytree(ARGOCD_CHART, dst)
        tpl = os.path.join(dst, 'templates/_lasuite.tpl')
        text = open(tpl).read()
        new = VALUES_TABLE.sub(lambda m: m.group(1) + table + m.group(3), text, count=1)
        assert VALUES_TABLE.search(text) and new.count('{{- define "cluster-argocd.lasuiteValues" -}}') == 1
        open(tpl, 'w').write(new)
        _charts[table] = dst
    return _charts[table]


def render_with(overrides, values_file=aoa, extra=(), real=False):
    with tempfile.NamedTemporaryFile('w', suffix='.yaml', dir=os.path.dirname(vars_file), delete=False) as f:
        yaml.safe_dump({'application': {'vars': overrides}}, f)
    try:
        return subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART if real else chart_for(values_file), '-f', values_file, '-f', vars_file, '-f', f.name, *extra], capture_output=True, text=True)
    finally:
        os.unlink(f.name)


def render_real(overrides, values_file=aoa, extra=()):
    """the real chart, with the table that the chart ships"""
    return render_with(overrides, values_file, extra, real=True)


def fails(overrides, values_file=aoa, extra=(), msg='application.vars', real=False):
    """the render fails, and with this message: a failure of the guard, not an unrelated error"""
    r = render_with(overrides, values_file, extra, real)
    return r.returncode != 0 and msg in r.stderr


def derived_from(src, mutate, name):
    d = yaml.safe_load(open(src))
    mutate(d)
    path = os.path.join(os.path.dirname(vars_file), name)
    with open(path, 'w') as f:
        yaml.safe_dump(d, f)
    return path


def derived(mutate, name):
    """a copy of values-aoa-lasuite.yaml changed by mutate(dict); returns its path"""
    d = yaml.safe_load(open(aoa))
    mutate(d)
    path = os.path.join(os.path.dirname(vars_file), name)
    with open(path, 'w') as f:
        yaml.safe_dump(d, f)
    return path


def no_apps(d):
    d['application']['enabled'] = False


check(render_with({}).returncode == 0, 'guard: the root with the test variables renders')
check(render_with({'platformName': '123'}).returncode == 0, 'guard: a numeric string platformName is a valid name')
for k in DECLARED:
    check(fails({k: str(DECLARED[k]) + PAYLOAD}, msg='printable ASCII'), 'guard: a real newline and a valuesObject line in %s make the render fail (printable ASCII rule)' % k)
# characters that no variable may hold, in a variable of the root and in one it does not declare: the message tells which rule caught it
for label, ch in (('a newline', '\n'), ('a carriage return', '\r'), ('NEL (U+0085)', '\u0085'), ('LS (U+2028)', '\u2028'), ('PS (U+2029)', '\u2029'),
                  ('a tab', '\t'), ('a space', ' '), ('a non ASCII letter', '\u00e9')):
    check(fails({'bucketPrefix': 'a' + ch + 'b'}, msg='printable ASCII'), 'guard: %s in a declared variable is refused by the printable ASCII rule' % label)
for label, ch in (('a single quote', "'"), ('a double quote', '"'), ('a backslash', '\\'), ('a backtick', '`'), ('an opening brace', '{'), ('a closing brace', '}')):
    check(fails({'bucketPrefix': 'a' + ch + 'b'}, msg='quote, a brace or a backslash'), 'guard: %s in a declared variable is refused by the quote rule' % label)
for label, ch in (('a newline', '\n'), ('NEL (U+0085)', '\u0085'), ('LS (U+2028)', '\u2028'), ('PS (U+2029)', '\u2029'), ('a single quote', "'"), ('a double quote', '"'),
                  ('a backslash', '\\'), ('an opening brace', '{'), ('nothing special', '')):
    check(fails({'someOtherVar': 'a' + ch + 'b'}, msg='is not a variable of this root'), 'guard: an undeclared variable holding %s is refused as undeclared' % label)
for k in ('platformNamespace', 'suiteNamespace', 'argocdNamespace', 'platformName', 'domain', 's3SecretName'):
    check(fails({k: ''}, msg='is required and must be a valid name'), 'guard: an empty %s makes the render fail' % k)
NSMSG = 'namespace of the cluster or of the root'
OUTSIDE = 'must start with lasuite-'
NAME = 'is required and must be a valid name'
for label, ov, msg in (('platformNamespace equal to suiteNamespace', {'suiteNamespace': 'lasuite-prod'}, 'must be two different namespaces'),
                       ('operatorNamespace as a variable (it is a fixed literal now)', {'operatorNamespace': 'lasuite-operator'}, 'is not a variable of this root'),
                       ('platformNamespace equal to the operator namespace', {'platformNamespace': 'lasuite-operator'}, NSMSG),
                       ('suiteNamespace equal to the operator namespace', {'suiteNamespace': 'lasuite-operator'}, NSMSG),
                       ('a quote in suiteNamespace', {'suiteNamespace': "a'b"}, 'quote, a brace or a backslash'),
                       ('a non string platformName', {'platformName': 123}, 'must be a string'),
                       ('a boolean platformName', {'platformName': True}, 'must be a string'),
                       ('an upper case platformName', {'platformName': 'Prod'}, NAME),
                       ('an underscore in platformName', {'platformName': 'x_y'}, NAME),
                       ('a dot in platformName', {'platformName': 'a.b'}, NAME),
                       ('a domain that is not a host name', {'domain': 'Bad_Domain'}, NAME),
                       ('a domain longer than 244 characters', {'domain': '.'.join(['a' * 60] * 4) + '.example.com'}, 'longer than 244'),
                       ('an s3SecretName that is not a name', {'s3SecretName': 'Bad_Name'}, NAME),
                       ('an s3Endpoint that is not a URL', {'s3Endpoint': 'ftp://x'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint in http', {'s3Endpoint': 'http://s3.example.com'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint that is the metadata address', {'s3Endpoint': 'https://169.254.169.254/latest'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint that is the metadata address in hexadecimal', {'s3Endpoint': 'https://0xa9fea9fe/latest'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint that is the loopback address in hexadecimal', {'s3Endpoint': 'https://0x7f.1'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint that is the loopback address as one number', {'s3Endpoint': 'https://0x7f000001'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint with the port 0', {'s3Endpoint': 'https://s3.example.com:0'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint with a leading zero in the port', {'s3Endpoint': 'https://s3.example.com:09'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint with a port above 65535', {'s3Endpoint': 'https://s3.example.com:99999'}, 'port above 65535'),
                       ('an s3Endpoint longer than 253 characters', {'s3Endpoint': 'https://' + '.'.join(['a' * 60] * 5)}, 'longer than 253'),
                       ('E1c an s3Endpoint with a path', {'s3Endpoint': 'https://s3.example.com/bucket'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('E1c an s3Endpoint with a path that could carry a token', {'s3Endpoint': 'https://s3.example.com/v1/AUTH_0123456789abcdef'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('E1c an s3Endpoint with a trailing slash', {'s3Endpoint': 'https://s3.example.com/'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Region that is not a region', {'s3Region': 'US_East'}, 'application.vars.s3Region is not valid'),
                       ('a domain with an upper case letter only', {'domain': 'Apps.corp.test'}, NAME),
                       ('a domain with an underscore only', {'domain': 'a_b.corp.test'}, NAME),
                       ('an s3SecretName with an upper case letter only', {'s3SecretName': 'Prod-s3'}, NAME),
                       ('an s3SecretName with two dots (not RFC 1123)', {'s3SecretName': 'a..b'}, NAME),
                       ('a platformName of 64 characters', {'platformName': 'a' * 64}, NAME),
                       ('a platformNamespace of 64 characters', {'platformNamespace': 'lasuite-' + 'a' * 56}, NAME),
                       ('a bucketPrefix of 55 characters', {'bucketPrefix': 'a' * 55}, 'bucketPrefix is longer than 54'),
                       ('an s3Region of 31 characters', {'s3Region': 'a' * 31}, 's3Region is longer than 30'),
                       ('an s3Endpoint on a .pod name', {'s3Endpoint': 'https://a.b.pod'}, 'at least three labels'),
                       ('argocdNamespace opensearch-operator (a fixed namespace of the operators)', {'argocdNamespace': 'opensearch-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace rhcertmanager-operator', {'argocdNamespace': 'rhcertmanager-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-marketplace', {'argocdNamespace': 'openshift-marketplace'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace cert-manager', {'argocdNamespace': 'cert-manager'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace cert-manager-operator', {'argocdNamespace': 'cert-manager-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace cnpg-system', {'argocdNamespace': 'cnpg-system'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace olm', {'argocdNamespace': 'olm'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace operators', {'argocdNamespace': 'operators'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-operators', {'argocdNamespace': 'openshift-operators'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-gitops-operator', {'argocdNamespace': 'openshift-gitops-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-cluster-node-tuning-operator', {'argocdNamespace': 'openshift-cluster-node-tuning-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('T3 an s3SecretName of 254 characters', {'s3SecretName': '.'.join(['a' * 63, 'b' * 63, 'c' * 63, 'd' * 62])}, 's3SecretName is longer than 253'),
                       ('T3 an s3SecretName that ends with a dash in a label', {'s3SecretName': 'a.b-'}, NAME),
                       ('an s3Region made of dashes', {'s3Region': '--'}, 'application.vars.s3Region is not valid'),
                       ('a bucketPrefix with two dots', {'bucketPrefix': 'a..b'}, 'application.vars.bucketPrefix is not valid'),
                       ('an s3Endpoint with two labels', {'s3Endpoint': 'https://minio.lasuite-prod:9000'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint with one label', {'s3Endpoint': 'https://kubernetes'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint on localhost', {'s3Endpoint': 'https://localhost'}, 'application.vars.s3Endpoint is required and must be a valid name'),
                       ('an s3Endpoint on a cluster service name', {'s3Endpoint': 'https://kubernetes.default.svc'}, 'at least three labels'),
                       ('an s3Endpoint on a .local name', {'s3Endpoint': 'https://s3.corp.local'}, 'at least three labels'),
                       ('an s3Endpoint on a .internal name', {'s3Endpoint': 'https://s3.corp.internal'}, 'at least three labels'),
                       ('an s3Endpoint on a .cluster name', {'s3Endpoint': 'https://s3.corp.cluster'}, 'at least three labels'),
                       ('an s3Endpoint on a .localhost name', {'s3Endpoint': 'https://s3.corp.localhost'}, 'at least three labels'),
                       ('E1c an s3Endpoint on a .localdomain name', {'s3Endpoint': 'https://s3.corp.localdomain'}, 'at least three labels'),
                       ('E1c an s3Endpoint on an upper case .HOME.ARPA name', {'s3Endpoint': 'https://s3.corp.HOME.ARPA'}, 'at least three labels'),
                       ('E1c an s3Endpoint on an upper case .LOCALDOMAIN name', {'s3Endpoint': 'https://s3.corp.LOCALDOMAIN'}, 'at least three labels'),
                       ('E1c an s3Endpoint on a .home.arpa name', {'s3Endpoint': 'https://s3.corp.home.arpa'}, 'at least three labels'),
                       ('a bucketPrefix that is not a bucket name', {'bucketPrefix': 'Bad'}, 'application.vars.bucketPrefix is not valid'),
                       ('a cnpgSource that is not a catalog name', {'cnpgSource': 'Bad_X'}, 'application.vars.cnpgSource is not valid'),
                       ('a cnpgSource that is a catalog of the cluster but not one of the two allowed', {'cnpgSource': 'redhat-operators'}, 'application.vars.cnpgSource is not valid'),
                       ('suiteNamespace openshift-gitops', {'suiteNamespace': 'openshift-gitops'}, NSMSG),
                       ('platformNamespace opensearch-operator (a fixed namespace of the root)', {'platformNamespace': 'opensearch-operator'}, NSMSG),
                       ('platformNamespace rhcertmanager-operator (a fixed namespace of the root)', {'platformNamespace': 'rhcertmanager-operator'}, NSMSG),
                       ('suiteNamespace default-cloudnativedb (a fixed namespace of the root)', {'suiteNamespace': 'default-cloudnativedb'}, NSMSG),
                       ('platformNamespace cnpg-system (the README says never enrol it)', {'platformNamespace': 'cnpg-system'}, NSMSG),
                       ('platformNamespace cert-manager (it holds the CA keys)', {'platformNamespace': 'cert-manager'}, NSMSG),
                       ('platformNamespace cert-manager-x (anything that starts with cert-manager)', {'platformNamespace': 'cert-manager-x'}, NSMSG),
                       ('suiteNamespace cert-manager-operator', {'suiteNamespace': 'cert-manager-operator'}, NSMSG),
                       ('suiteNamespace operators', {'suiteNamespace': 'operators'}, NSMSG),
                       ('platformNamespace argocd', {'platformNamespace': 'argocd'}, NSMSG),
                       ('a platformNamespace outside the pattern of the AppProject (a team namespace)', {'platformNamespace': 'team-a-app'}, OUTSIDE),
                       ('a suiteNamespace outside the pattern (istio-system)', {'suiteNamespace': 'istio-system'}, OUTSIDE),
                       ('suiteNamespace equal to argocdNamespace', {'argocdNamespace': 'lasuite-prod-suite'}, NSMSG),
                       ('argocdNamespace kube-system', {'argocdNamespace': 'kube-system'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace that is not the namespace of the Applications', {'argocdNamespace': 'team-a-gitops'}, 'not in application.vars.argocdNamespace'),
                       ('argocdNamespace that is a YAML boolean when it differs from the Applications', {'argocdNamespace': 'on'}, 'not in application.vars.argocdNamespace')):
    check(fails(ov, msg=msg), 'guard: %s makes the render fail (%s)' % (label, msg))
# a value of s3Endpoint, s3SecretName, s3Region or bucketPrefix is never printed in an error (an endpoint can carry credentials)
for k, v, mark in (('s3Endpoint', 'https://user:secretpass@s3.example.com', 'secretpass'), ('s3SecretName', 'Bad_Secret_Name', 'Bad_Secret'), ('s3Region', 'Bad_Region_9', 'Bad_Region'), ('bucketPrefix', 'Bad_Prefix_9', 'Bad_Prefix'),
                    ('s3Endpoint', 'https://s3.example.com:99999/MARKPORT', 'MARKPORT'), ('s3Endpoint', 'https://MARKHOST.local/x', 'MARKHOST'), ('s3Endpoint', 'https://MARKTWO.example/x', 'MARKTWO'),
                    ('s3Endpoint', 'https://s3.example.com/' + 'MARKLONG' + 'a' * 250, 'MARKLONG')):
    r = render_with({k: v})
    check(r.returncode != 0 and 'application.vars.%s' % k in r.stderr and mark not in r.stderr, 'guard: the error for an invalid %s (%s) does not echo its value' % (k, mark))
# the ready-to-paste snippet of the README (upgrade paragraph) renders as a values overlay, with the destinations it names
readme = open(os.path.join(root, 'charts/cluster-argocd/README.md')).read()
sn = readme[readme.index('**Upgrading an existing root.**'):]
sn = sn[sn.index('```yaml\n') + 8:]
sn = sn[:sn.index('```')]
snip = os.path.join(os.path.dirname(vars_file), 'snippet.yaml')
open(snip, 'w').write(sn)
r = subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART, '-f', aoa, '-f', vars_file, '-f', snip], capture_output=True, text=True)
SIX_OF_CHART = ['rhcertmanager-operator', 'default-cloudnativedb', 'opensearch-operator', 'openshift-cluster-node-tuning-operator', 'openshift-marketplace', 'lasuite-operator']


def rendered_destinations(res):
    """the namespaces of the destinations of the rendered AppProject, or None when the render failed"""
    if res.returncode != 0:
        return None
    prjs = [d for d in yaml.safe_load_all(res.stdout) if d and d.get('kind') == 'AppProject']
    return [x['namespace'] for x in prjs[0]['spec']['destinations']] if prjs else None


# E1d v2: the snippet renders the exact destinations (the six of the chart, then the two namespaces of its variables), and a snippet with
# another suiteNamespace renders nothing
check(rendered_destinations(r) == SIX_OF_CHART + ['lasuite-prod', 'lasuite-prod-suite'], 'the snippet of the README upgrade paragraph renders the six destinations of the chart and its two namespaces (rc=%d %s)' % (r.returncode, r.stderr[:120].replace(chr(10), ' ')))
open(snip, 'w').write(sn.replace('lasuite-prod-suite', 'team-suite'))
r = subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART, '-f', aoa, '-f', vars_file, '-f', snip], capture_output=True, text=True)
check(r.returncode != 0 and 'must start with lasuite-' in r.stderr and rendered_destinations(r) is None, 'the same snippet with a suiteNamespace outside lasuite- is refused, and renders nothing')
# T3 boundaries: the longest accepted values render (the 55, 31 and 254 character cases are in the table above)
for k, v in (('bucketPrefix', 'a' * 54), ('s3Region', 'a' * 30), ('s3SecretName', '.'.join(['a' * 63, 'b' * 63, 'c' * 63, 'd' * 61]))):
    check(len(v) in (54, 30, 253) and render_with({k: v}).returncode == 0, 'guard: %s of %d characters renders (the longest accepted)' % (k, len(v)))
# argocdNamespace, on the copy of the file where the Applications and the AppProject are in my-gitops (so that the check of their namespace passes and only these rules can fail)
for label, ov, msg in (('argocdNamespace equal to platformNamespace', {'argocdNamespace': 'lasuite-prod'}, NSMSG),
                       ('argocdNamespace equal to suiteNamespace', {'argocdNamespace': 'lasuite-prod-suite'}, NSMSG),
                       ('argocdNamespace equal to the operator namespace', {'argocdNamespace': 'lasuite-operator'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace kube-system', {'argocdNamespace': 'kube-system'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-config (E1c: any openshift-* name but openshift-gitops is refused)', {'argocdNamespace': 'openshift-config'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-monitoring (E1c: any openshift-* name but openshift-gitops is refused)', {'argocdNamespace': 'openshift-monitoring'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-gitops-x (E1c: any openshift-* name but openshift-gitops is refused)', {'argocdNamespace': 'openshift-gitops-x'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift-x (E1c: any openshift-* name but openshift-gitops is refused)', {'argocdNamespace': 'openshift-x'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace openshift (E1c: any openshift-* name but openshift-gitops is refused)', {'argocdNamespace': 'openshift'}, 'it is a namespace of the cluster (default, kube-*'),
                       ('argocdNamespace default', {'argocdNamespace': 'default'}, 'it is a namespace of the cluster (default, kube-*')):
    check(fails(ov, aoa_gitops, msg=msg), 'guard (Applications in my-gitops): %s makes the render fail (%s)' % (label, msg))
check(render_with({'argocdNamespace': 'my-gitops'}, aoa_gitops).returncode == 0, 'guard: argocdNamespace my-gitops renders when the Applications and the AppProject are in my-gitops')
# the variable namespacePrefix is gone: the perimeter is the AppProject, not a variable that the party it constrains sets
check(fails({'namespacePrefix': 'lasuite-'}, msg='is not a variable of this root'), 'guard: namespacePrefix is no longer a variable (the perimeter is written in the AppProject)')

# argocdNamespace is the namespace of the Applications and of the AppProject: a root where they differ is refused, from either side
one_prj = derived(lambda d: d['argocd_project']['list'][0].update(namespace='team-a-gitops'), 'prj-ns.yaml')
check(fails({}, one_prj, msg='AppProject lasuite is in the namespace'), 'guard: an AppProject in another namespace than argocdNamespace makes the render fail')
one_app = derived(lambda d: d['application']['list'][0].update(namespace='team-a-gitops'), 'app-ns.yaml')
check(fails({}, one_app, msg='is in the namespace'), 'guard: one Application in another namespace than argocdNamespace makes the render fail')


# the perimeter: one AppProject named lasuite with literal in-cluster destinations, every Application in it and on the cluster of the instance
def second_project(d):
    d['argocd_project']['list'].append({'name': 'wide', 'namespace': 'openshift-gitops', 'destinations': [{'namespace': '*', 'server': '*'}]})


def renamed_project(d):
    d['argocd_project']['list'][0]['name'] = 'other'


def app_in_default(d):
    d['application']['list'][3]['project'] = 'default'


def app_without_project(d):
    d['application']['list'][3].pop('project', None)


def app_external(d):
    d['application']['list'][3]['server'] = 'https://other.example.com:6443'


def project_disabled(d):
    d['argocd_project']['enabled'] = False


def wide_destination(d):
    d['argocd_project']['list'][0]['destinations'].append({'namespace': '*', 'server': 'https://kubernetes.default.svc'})


def kube_destination(d):
    d['argocd_project']['list'][0]['destinations'].append({'namespace': 'kube-*', 'server': 'https://kubernetes.default.svc'})


def open_pattern(d):
    d['argocd_project']['list'][0]['destinations'] = [x for x in d['argocd_project']['list'][0]['destinations'] if x['namespace'] != 'lasuite-*']
    d['argocd_project']['list'][0]['destinations'].append({'namespace': 'o*', 'server': 'https://kubernetes.default.svc'})


def external_destination(d):
    d['argocd_project']['list'][0]['destinations'][0]['server'] = 'https://other.example.com:6443'


def dest_key(d):
    d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-extra', 'name': '*', 'server': 'https://kubernetes.default.svc'})


def dest_mut(ns):
    def m(d):
        d['argocd_project']['list'][0]['destinations'].append({'namespace': ns, 'server': 'https://kubernetes.default.svc'})
    return m


def no_operator_destination(d):
    d['argocd_project']['list'][0]['destinations'] = [x for x in d['argocd_project']['list'][0]['destinations'] if x['namespace'] != 'lasuite-operator']


def frozen_mut(key, value):
    def m(d):
        d['argocd_project']['list'][0][key] = value
    return m


def drop_key(key):
    def m(d):
        d['argocd_project']['list'][0].pop(key, None)
    return m


def other_role(d):
    d['argocd_project']['list'][0]['roles'].append({'name': 'other', 'policies': [], 'groups': ['system:authenticated']})


def role_policy(d):
    d['argocd_project']['list'][0]['roles'][0]['policies'].append('p, proj:lasuite:admin, *, *, */*, allow-all')


def role_key(d):
    d['argocd_project']['list'][0]['roles'][0]['extra'] = 'x'


def app_repo(url):
    def m(d):
        d['application']['list'][3].setdefault('source', {})['repo'] = url
    return m


def enable_switch(key):
    def m(d):
        d[key] = dict(d.get(key) or {}, enabled=True)
    return m


def readd_admin_group(d):
    d['argocd_project']['list'][0]['roles'][0]['groups'].append('admin')


def app_rev(rev):
    def m(d):
        d['application']['list'][3]['source']['rev'] = rev
    return m


def app_source(**kw):
    def m(d):
        src = d['application']['list'][3]['source']
        d['application']['list'][3]['source'] = dict({'chart': src['chart'], 'rev': src['rev']}, **kw)
    return m


def app_with_path(d):
    d['application']['list'][3]['source']['path'] = 'charts/x'


def app_no_chart(d):
    d['application']['list'][3]['source'] = {'rev': '21.3.474'}


def app_path_source(d):
    d['application']['list'][3]['source'] = {'path': 'charts/x'}


def widen_roles(d):
    d['argocd_project']['list'][0]['roles'][0]['groups'].append('system:authenticated')


def templated_destination(d):
    d['argocd_project']['list'][0]['destinations'].append({'namespace': '{{ .vars.suiteNamespace }}', 'server': 'https://kubernetes.default.svc'})


FROZEN_DEST = 'AppProject lasuite: destinations differs from the chart'
APP_FACT = ('T1a repo is another repository while repoURL is the stable index (repo is read first)', 'T1b rev is master while targetRevision is exact (rev is read first)', 'T1c an empty repo (the schema refuses it: it would fall back to repoURL)', 'T1d an empty rev (the schema refuses it: it would fall back to targetRevision)', 'T2 a revision with an expression after the version', 'T2 a revision with a pre-release suffix', 'T2 a revision with a trailing newline', 'T2 a revision with a v prefix', 'an Application whose revision is a wildcard', 'an Application whose revision is a range', 'an Application whose revision is two numbers', 'an Application whose revision is a branch', 'an Application with a chart and a path', 'an Application with a revision and no chart', 'an Application that is a path source (no chart: another default repository)', 'an Application in the AppProject default', 'an Application with no project (the template default is cluster-admin)', 'an Application that deploys to another cluster')
for label, mut, msg in (('a second AppProject', second_project, 'exactly one AppProject'),
                        ('an AppProject not named lasuite', renamed_project, 'must be named lasuite'),
                        ('an Application in the AppProject default', app_in_default, 'not in lasuite'),
                        ('an Application with no project (the template default is cluster-admin)', app_without_project, 'not in lasuite'),
                        ('an Application that deploys to another cluster', app_external, 'not to the cluster of the instance'),
                        ('argocd_project disabled', project_disabled, 'argocd_project.enabled must be true'),
                        ('a destination namespace * in the AppProject', wide_destination, FROZEN_DEST),
                        ('a destination pattern kube-* in the AppProject', kube_destination, FROZEN_DEST),
                        ('a destination with a name key', dest_key, FROZEN_DEST),
                        ('a destination pattern o* in the AppProject', open_pattern, FROZEN_DEST),
                        ('a destination pattern openshift-e*', dest_mut('openshift-e*'), FROZEN_DEST),
                        ('a destination pattern kube-a*', dest_mut('kube-a*'), FROZEN_DEST),
                        ('a destination pattern a*', dest_mut('a*'), FROZEN_DEST),
                        ('a destination pattern lasuite* (no dash)', dest_mut('lasuite*'), FROZEN_DEST),
                        ('a destination pattern default-*', dest_mut('default-*'), FROZEN_DEST),
                        ('a destination pattern opensearch-*', dest_mut('opensearch-*'), FROZEN_DEST),
                        ('a destination pattern olm-*', dest_mut('olm-*'), FROZEN_DEST),
                        ('a destination pattern openshift-gitops-*', dest_mut('openshift-gitops-*'), FROZEN_DEST),
                        ('an exact destination outside lasuite- (open-cluster-management)', dest_mut('open-cluster-management'), FROZEN_DEST),
                        ('an exact destination outside lasuite- (team-a)', dest_mut('team-a'), FROZEN_DEST),
                        ('a destination pattern outside lasuite- (team-a-*)', dest_mut('team-a-*'), FROZEN_DEST),
                        ('a destination pattern openshift-x-*', dest_mut('openshift-x-*'), FROZEN_DEST),
                        ('a destination pattern cert-manager-x-*', dest_mut('cert-manager-x-*'), FROZEN_DEST),
                        ('a destination pattern cert-* (reverse: a prefix of cert-manager)', dest_mut('cert-*'), FROZEN_DEST),
                        ('a destination pattern operators-x-*', dest_mut('operators-x-*'), FROZEN_DEST),
                        ('a destination pattern cnpg-system-x-*', dest_mut('cnpg-system-x-*'), FROZEN_DEST),
                        ('a destination pattern cnpg-* (reverse: a prefix of cnpg-system)', dest_mut('cnpg-*'), FROZEN_DEST),
                        ('a destination pattern argocd-x-*', dest_mut('argocd-x-*'), FROZEN_DEST),
                        ('a destination pattern rhcertmanager-x-*', dest_mut('rhcertmanager-x-*'), FROZEN_DEST),
                        ('a destination pattern rhcertmanager-*', dest_mut('rhcertmanager-*'), FROZEN_DEST),
                        ('a destination pattern kube-x-*', dest_mut('kube-x-*'), FROZEN_DEST),
                        ('a destination pattern olm-x-*', dest_mut('olm-x-*'), FROZEN_DEST),
                        ('a destination pattern opensearch-x-*', dest_mut('opensearch-x-*'), FROZEN_DEST),
                        ('a destination pattern default-x-*', dest_mut('default-x-*'), FROZEN_DEST),
                        ('the exact destination kube-system', dest_mut('kube-system'), FROZEN_DEST),
                        ('the exact destination openshift-etcd', dest_mut('openshift-etcd'), FROZEN_DEST),
                        ('the exact destination argocd', dest_mut('argocd'), FROZEN_DEST),
                        ('the exact destination cert-manager', dest_mut('cert-manager'), FROZEN_DEST),
                        ('no exact destination for the operator namespace', no_operator_destination, FROZEN_DEST),
                        ('a sourceRepos that is a wildcard', frozen_mut('sourceRepos', ['*']), 'sourceRepos differs from the chart'),
                        ('a clusterResourceWhitelist that allows every kind', frozen_mut('clusterResourceWhitelist', [{'group': '*', 'kind': '*'}]), 'clusterResourceWhitelist differs from the chart'),
                        ('a project role that grants system:authenticated', widen_roles, 'roles differs from the chart'),
                        ('the bare group admin back in the project role', readd_admin_group, 'roles differs from the chart'),
                        ('a missing sourceRepos (it falls back to a wildcard)', drop_key('sourceRepos'), 'sourceRepos differs from the chart'),
                        ('a missing clusterResourceWhitelist (it falls back to every kind)', drop_key('clusterResourceWhitelist'), 'clusterResourceWhitelist differs from the chart'),
                        ('a sourceRepos entry that is another channel of the repository', frozen_mut('sourceRepos', ['https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/devel']), 'sourceRepos differs from the chart'),
                        ('a role named other', other_role, 'roles differs from the chart'),
                        ('a role with a policy that the chart does not list', role_policy, 'roles differs from the chart'),
                        ('a role key that is not allowed', role_key, 'roles differs from the chart'),
                        ('an Application that is a path source (no chart: another default repository)', app_path_source, 'source.path is not allowed'),
                        ('an Application with a revision and no chart', app_no_chart, 'must be a Helm repository source'),
                        ('T1a repo is another repository while repoURL is the stable index (repo is read first)', app_source(repo='https://charts.invalid.example/stable', repoURL=STABLE_URL), 'another repository than the stable index'),
                        ('T1b rev is master while targetRevision is exact (rev is read first)', app_source(rev='master', targetRevision='21.3.474', repo=STABLE_URL), 'source.rev must be an exact chart version'),
                        ('T1c an empty repo (the schema refuses it: it would fall back to repoURL)', app_source(repo='', repoURL='https://charts.invalid.example/stable'), 'minLength'),
                        ('T1d an empty rev (the schema refuses it: it would fall back to targetRevision)', app_source(rev='', targetRevision='>=21.3.0'), 'minLength'),
                        ('T2 a revision with an expression after the version', app_rev('21.3.474 || >=0'), 'source.rev must be an exact chart version'),
                        ('T2 a revision with a pre-release suffix', app_rev('21.3.474-rc.1'), 'source.rev must be an exact chart version'),
                        ('T2 a revision with a trailing newline', app_rev('21.3.474\n'), 'source.rev must be an exact chart version'),
                        ('T2 a revision with a v prefix', app_rev('v21.3.474'), 'source.rev must be an exact chart version'),
                        ('an Application whose revision is a wildcard', app_rev('*'), 'source.rev must be an exact chart version'),
                        ('an Application whose revision is a range', app_rev('>=21.3.0'), 'source.rev must be an exact chart version'),
                        ('an Application whose revision is two numbers', app_rev('21.3'), 'source.rev must be an exact chart version'),
                        ('an Application whose revision is a branch', app_rev('master'), 'source.rev must be an exact chart version'),
                        ('an Application with a chart and a path', app_with_path, 'source.path is not allowed'),
                        ('an Application that reads another repository', app_repo('http://charts.invalid.example/'), 'another repository than the stable index'),
                        ('an Application that reads the devel repository', app_repo('https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/devel'), 'another repository than the stable index'),
                        ('project.enabled true (the root renders nothing else)', enable_switch('project'), 'project.enabled must be false'),
                        ('operator.enabled true', enable_switch('operator'), 'operator.enabled must be false'),
                        ('argocd.enabled true', enable_switch('argocd'), 'argocd.enabled must be false'),
                        ('argocd_repocreds.enabled true', enable_switch('argocd_repocreds'), 'argocd_repocreds.enabled must be false'),
                        ('argocd_export.enabled true', enable_switch('argocd_export'), 'argocd_export.enabled must be false'),
                        ('a sourceNamespaces key on the AppProject', frozen_mut('sourceNamespaces', ['*']), 'the key sourceNamespaces is not allowed'),
                        ('a namespaceResourceWhitelist key on the AppProject', frozen_mut('namespaceResourceWhitelist', [{'group': '*', 'kind': '*'}]), 'the key namespaceResourceWhitelist is not allowed'),
                        ('a destinationServiceAccounts key on the AppProject', frozen_mut('destinationServiceAccounts', []), 'the key destinationServiceAccounts is not allowed'),
                        ('a destination of the AppProject on another cluster', external_destination, FROZEN_DEST),
                        ('a destination of the AppProject templated from a variable', templated_destination, FROZEN_DEST)):
    check(fails({}, derived(mut, 'perimeter.yaml'), msg=msg), 'guard perimeter: %s makes the render fail (%s)' % (label, msg))
    if label not in APP_FACT and label != 'argocd_project disabled':
        check(fails({}, derived(lambda d, mut=mut: (mut(d), no_apps(d)), 'perimeter-off.yaml'), msg=msg),
              'guard perimeter: %s fails with no Application rendered too (the guard of the AppProject)' % label)


# on the copy where the instance is my-gitops: an Application without namespace takes the default of the chart (openshift-gitops), which is not argocdNamespace
no_ns = derived_from(aoa_gitops, lambda d: d['application']['list'][0].pop('namespace', None), 'no-ns.yaml')
check(fails({}, no_ns, msg='is in the namespace'), 'guard (Applications in my-gitops): an Application without namespace is refused, it does not default to argocdNamespace')
pre = derived_from(aoa_gitops, dest_mut('my-gitops-x-*'), 'my-gitops-prefix.yaml')
check(fails({}, pre, msg='AppProject lasuite: destinations differs from the chart'), 'guard (Applications in my-gitops): a destination pattern that starts with argocdNamespace is refused (E1d: the destinations are frozen)')
# T1 positive cases: repo is read before repoURL and rev before targetRevision, by the guard AND by the template, so the rendered Application carries the value that the guard checked
for label, kw, want_repo, want_rev in (('repo is the stable index and repoURL another repository', dict(repo=STABLE_URL, repoURL='https://charts.invalid.example/stable'), STABLE_URL, '21.3.418'),
                                       ('rev is exact and targetRevision a wildcard', dict(rev='21.3.474', targetRevision='*'), STABLE_URL, '21.3.474')):
    path = derived(app_source(**kw), 't1.yaml')
    r = render_with({}, path)
    got = {d['metadata']['name']: d for d in yaml.safe_load_all(r.stdout) if d and d['kind'] == 'Application'} if r.returncode == 0 else {}
    sp = got.get('lasuite-cloudnativedb-operator', {}).get('spec', {}).get('source', {})
    check(r.returncode == 0 and sp.get('repoURL') == want_repo and sp.get('targetRevision') == want_rev, 'T1: %s renders, and the rendered repoURL and targetRevision are the ones the guard checked' % label)
# a namespace such as "true" must reach the label as a string, never a boolean
def to_true(d):
    for a in d['application']['list']:
        a['namespace'] = 'true'
    for prj in d['argocd_project']['list']:
        prj['namespace'] = 'true'
        for x in prj['destinations']:
            if x['namespace'] == 'openshift-gitops':
                x['namespace'] = 'true'
    d['application']['vars']['argocdNamespace'] = 'true'


true_ns = derived(to_true, 'aoa-true.yaml')
r = subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART, '-f', true_ns, '-f', vars_file, '--set-string', 'application.vars.argocdNamespace=true'], capture_output=True, text=True)
apps_true = {d['metadata']['name']: d for d in yaml.safe_load_all(r.stdout) if d and d['kind'] == 'Application'} if r.returncode == 0 else {}
for n in ('lasuite-opensearch-project', 'lasuite-rhbk-project', 'lasuite-suite-project'):
    lbl = ((strict(apps_true[n]['spec']['source']['helm']['values'])['project']['project']['additionalLabels']) if apps_true else None)
    check(isinstance(lbl, str) and strict(lbl).get('argocd.argoproj.io/managed-by') == 'true', 'argocdNamespace "true" reaches the label managed-by of %s as the string "true"' % n)

# the guard runs for the AppProject even when no Application is rendered (the AppProject whitelists ClusterRole, ClusterRoleBinding and SCC)
off = derived(no_apps, 'no-apps.yaml')
check(fails({}, off, msg='application.enabled must be true'),
      'guard: with application.enabled false the root is refused (it would render no Application, and the parent Application would prune the 15 children)')
check(fails({'platformNamespace': '*'}, off) and fails({'platformNamespace': ''}, off) and fails({'platformNamespace': 'kube-system'}, off),
      'guard: with no Application rendered, a wildcard, an empty or a reserved namespace still makes the AppProject render fail')
guard_off = derived(lambda d: (d['argocd_project']['list'][0].update(guard=False), d['argocd_project']['list'][0].pop('templated', None), no_apps(d)), 'guard-off.yaml')
check(fails({'platformNamespace': '*'}, guard_off) and fails({'platformNamespace': 'kube-system'}, guard_off),
      'the AppProject named lasuite runs the guard with guard: false, no templated and no Application rendered')
# a generic AppProject is not touched: a templated AppProject of another name, with its own variables, still renders
generic = os.path.join(os.path.dirname(vars_file), 'generic.yaml')
with open(generic, 'w') as gf:
    yaml.safe_dump({'argocd_project': {'enabled': True, 'list': [{'name': 'team', 'namespace': 'openshift-gitops', 'templated': True,
                                                                  'destinations': [{'namespace': '{{ .vars.ns }}', 'server': 'https://kubernetes.default.svc'}]}]},
                    'application': {'enabled': False, 'vars': {'ns': 'team-a'}}}, gf)
r = subprocess.run(['helm', 'template', 'x', ARGOCD_CHART, '-f', generic], capture_output=True, text=True)
check(r.returncode != 0 and 'is not a variable of this root' in r.stderr, 'owner decision: the guard always runs when application.vars is set, so a generic templated root with its own variables is refused (application.vars is the variables of this root)')
# the guard key is a boolean: the name of a template is not accepted (the schema refuses it, and the template of the guard is fixed in templates/appproject.yaml)
str_guard = derived(lambda d: d['argocd_project']['list'][0].update(guard='cluster-argocd.labels'), 'str-guard.yaml')
r = render_with({}, str_guard)
check(r.returncode != 0 and 'guard' in r.stderr, 'the guard key is a boolean: a template name is refused')


# E1c, values author: what an Application may carry besides the chart (the five charts, an exact version, the key values of helm, the sync options, the ignored differences)
APP = 3


def app_set(**kw):
    def m(d):
        d['application']['list'][APP].update(kw)
    return m


def app_src(**kw):
    def m(d):
        d['application']['list'][APP]['source'].update(kw)
    return m


def app_helm_add(text):
    def m(d):
        d['application']['list'][APP]['helm'] = d['application']['list'][APP]['helm'] + text
    return m


def app_sync(fn):
    def m(d):
        a = d['application']['list'][APP]
        a['syncPolicy'] = fn(yaml.safe_load(a['syncPolicy']))
    return m


def app_ign(text):
    def m(d):
        d['application']['list'][APP]['ignoreDifferences'] = text
    return m


def app_str_add(key, text):
    def m(d):
        a = d['application']['list'][APP]
        a[key] = a.get(key, '') + text
    return m


def app_name(name):
    def m(d):
        d['application']['list'][APP]['name'] = name
    return m


def app_helm_pre(text):
    def m(d):
        d['application']['list'][APP]['helm'] = text + d['application']['list'][APP]['helm']
    return m


def only_app_no_project(d):
    """one Application of the AppProject lasuite with no helm and no templated, and the AppProject disabled: only the guard of the Application itself can refuse it"""
    a = d['application']['list'][APP]
    a.pop('helm', None)
    a.pop('templated', None)
    d['application']['list'] = [a]
    d['argocd_project']['enabled'] = False


def retry_with(**kw):
    def f(sp):
        sp['retry'] = dict(sp['retry'], **kw)
        return yaml.safe_dump(sp)
    return f


def drop_opt(opt):
    def f(sp):
        sp['syncOptions'] = [o for o in sp['syncOptions'] if o != opt]
        return yaml.safe_dump(sp)
    return f


def add_opt(opt):
    def f(sp):
        sp['syncOptions'].append(opt)
        return yaml.safe_dump(sp)
    return f


def add_key(k, v):
    def f(sp):
        sp[k] = v
        return yaml.safe_dump(sp)
    return f


def quoted_trick(opening, closing):
    """a helm string whose only line `values: |` sits inside a quoted scalar that spans three lines: the guard counts it, a YAML parser does not see a key values"""
    return '{{- $_ := include "cluster-argocd.lasuiteGuard" . }}\n ' + opening + '\nvalues: |\n ' + closing + '\n'


E1C = (('E1c a chart that is not one of the five', app_src(chart='cluster-argocd'), 'is not one of the five charts'),
       ('E1c a chart named like another package of the bucket', app_src(chart='cluster-rhbk-x'), 'is not one of the five charts'),
       ('E1c a rev with a leading zero in the minor', app_src(rev='21.03.474'), 'exact chart version'),
       ('E1c a rev with a leading zero in the major', app_src(rev='021.3.474'), 'exact chart version'),
       ('E1c a rev with a leading zero in the patch', app_src(rev='21.3.0474'), 'exact chart version'),
       ('E1c a helm key valueFiles at the left margin (repo-server fetch of a URL)', app_helm_add('valueFiles:\n  - https://x.example.com/v.yaml\n'), 'helm may hold the key values only'),
       ('E1c a helm key parameters', app_helm_add('parameters:\n  - name: a\n    value: b\n'), 'helm may hold the key values only'),
       ('E1c a helm key fileParameters', app_helm_add('fileParameters:\n  - name: a\n    path: /x\n'), 'helm may hold the key values only'),
       ('E1c a helm key in flow style', app_helm_add('{valueFiles: [x]}\n'), 'helm may hold the key values only'),
       ('E1c a quoted helm key', app_helm_add('"valueFiles": [x]\n'), 'helm may hold the key values only'),
       ('E1c a helm key after a NEL in a line of the block', app_helm_add('  \u0085valueFiles: [x]\n'), 'printable ASCII and line feeds'),
       ('E1c a helm key after an LS in a line of the block', app_helm_add('  \u2028valueFiles: [x]\n'), 'printable ASCII and line feeds'),
       ('E1c a helm key after a carriage return', app_helm_add('\rvalueFiles: [x]\n'), 'printable ASCII and line feeds'),
       ('E1c a template action other than .vars in helm', app_helm_add('  x: "{{ .Values.argocd_project }}"\n'), 'a template action other than .vars.NAME'),
       ('E1c a helm string with no key values and an indented key valueFiles', app_set(helm='{{- $_ := include "cluster-argocd.lasuiteGuard" . }}\n valueFiles:\n  - https://x.example.com/v.yaml\n'), 'helm must hold exactly one key values'),
       ('E1c a helm string with the key values twice', app_helm_add('values: |\n  a: b\n'), 'helm must hold exactly one key values'),
       ('E1c a CR in syncPolicy that hides a key sources from the guard', app_str_add('syncPolicy', '\r  sources:\r  - repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable\r    chart: cluster-anything\r    targetRevision: 1.0.0'), 'syncPolicy holds a character other than printable ASCII'),
       ('E1c a CR in ignoreDifferences that starts a new document', app_str_add('ignoreDifferences', '\r---\rkind: ConfigMap\rapiVersion: v1\rmetadata:\r  name: injected\r  namespace: kube-system'), 'ignoreDifferences holds a character other than printable ASCII'),
       ('E1c a NEL in syncPolicy that hides a key sources from the guard', app_str_add('syncPolicy', '\u0085  sources:\u0085  - repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable\u0085    chart: cluster-anything\u0085    targetRevision: 1.0.0'), 'syncPolicy holds a character other than printable ASCII'),
       ('E1c a NEL in ignoreDifferences that starts a new document', app_str_add('ignoreDifferences', '\u0085---\u0085kind: ConfigMap\u0085apiVersion: v1\u0085metadata:\u0085  name: injected\u0085  namespace: kube-system'), 'ignoreDifferences holds a character other than printable ASCII'),
       ('E1c a LS in syncPolicy that hides a key sources from the guard', app_str_add('syncPolicy', '\u2028  sources:\u2028  - repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable\u2028    chart: cluster-anything\u2028    targetRevision: 1.0.0'), 'syncPolicy holds a character other than printable ASCII'),
       ('E1c a LS in ignoreDifferences that starts a new document', app_str_add('ignoreDifferences', '\u2028---\u2028kind: ConfigMap\u2028apiVersion: v1\u2028metadata:\u2028  name: injected\u2028  namespace: kube-system'), 'ignoreDifferences holds a character other than printable ASCII'),
       ('E1c a PS in syncPolicy that hides a key sources from the guard', app_str_add('syncPolicy', '\u2029  sources:\u2029  - repoURL: https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable\u2029    chart: cluster-anything\u2029    targetRevision: 1.0.0'), 'syncPolicy holds a character other than printable ASCII'),
       ('E1c a PS in ignoreDifferences that starts a new document', app_str_add('ignoreDifferences', '\u2029---\u2029kind: ConfigMap\u2029apiVersion: v1\u2029metadata:\u2029  name: injected\u2029  namespace: kube-system'), 'ignoreDifferences holds a character other than printable ASCII'),
       ('E1c an Application name that closes the quote and starts a document', app_name('lasuite-x"\n---\nkind: ConfigMap\napiVersion: v1\nmetadata:\n  name: marker-unjudged\n  labels:\n    x: "y'), 'the name must be a DNS label'),
       ('E1c an Application name in capitals', app_name('Lasuite-X'), 'the name must be a DNS label'),
       ('E1c an Application name of 64 characters', app_name('a' * 64), 'the name must be a DNS label'),
       ('E1c an Application name with a quote', app_name('a"b'), 'the name must be a DNS label'),
       ('E1c a trimming comment that glues an indented key valueFiles to the previous line', app_helm_pre('{{- /* c */ -}}\n  valueFiles: [https://attacker.example/values.yaml]\n'), 'helm may hold the key values only'),
       ('E1c a trimming comment before an indented line, on the left of the guard call', app_helm_pre('  valueFiles: [https://attacker.example/values.yaml]\n{{- /* c */ -}}\n'), 'helm may hold the key values only'),
       ('E1c a trimming comment on the left only', app_helm_pre('{{- /* c */}}\n'), 'helm may hold the key values only'),
       ('E1c a CR in destinationNamespace', app_set(destinationNamespace='lasuite-x\rkind: x'), 'destinationNamespace holds a character other than printable ASCII'),
       ('E1c a syncPolicy that holds the key retry twice', app_str_add('syncPolicy', '\nretry:\n  limit: 1\n'), 'syncPolicy holds a key twice'),
       ('E1c a syncPolicy that holds the key syncOptions twice', app_str_add('syncPolicy', '\nsyncOptions:\n  - CreateNamespace=false\n  - FailOnSharedResource=true\n'), 'syncPolicy holds a key twice'),
       ('E1c a retry limit of 1000', app_sync(retry_with(limit=1000)), 'syncPolicy.retry.limit must be a number from 0 to 20'),
       ('E1c a retry limit that is a string', app_sync(retry_with(limit='ten')), 'syncPolicy.retry.limit must be a number from 0 to 20'),
       ('E1c a retry key that is not allowed', app_sync(retry_with(refresh=True)), 'syncPolicy.retry.refresh is not allowed'),
       ('E1c a retry backoff key that is not allowed', app_sync(retry_with(backoff={'duration': '30s', 'x': '1'})), 'syncPolicy.retry.backoff.x is not allowed'),
       ('E1c a retry backoff duration that is not a duration', app_sync(retry_with(backoff={'duration': 'long'})), 'syncPolicy.retry.backoff.duration is not allowed or is not a number or a duration'),
       ('E1c ignoreDifferences on the whole labels of a Namespace', app_ign('- kind: Namespace\n  jsonPointers:\n    - /metadata/labels\n'), 'must not hide the labels and annotations of the root'),
       ('E1c ignoreDifferences on the whole annotations of a Namespace', app_ign('- kind: Namespace\n  jsonPointers:\n    - /metadata/annotations\n'), 'must not hide the labels and annotations of the root'),
       ('E1c ignoreDifferences on the jq labels of a Namespace', app_ign("- kind: Namespace\n  jqPathExpressions:\n    - '.metadata.labels'\n"), 'must not hide the labels and annotations of the root'),
       ('E1c ignoreDifferences on the label managed-by', app_ign("- kind: Namespace\n  jqPathExpressions:\n    - '.metadata.labels.\"argocd.argoproj.io/managed-by\"'\n"), 'must not hide the labels and annotations of the root'),
       ('E1c ignoreDifferences on a label of lasuite.startx.fr', app_ign("- kind: Namespace\n  jsonPointers:\n    - /metadata/labels/lasuite.startx.fr~1platform\n"), 'must not hide the labels and annotations of the root'),
       ('E1c an Application of the AppProject lasuite with no helm, the AppProject disabled', only_app_no_project, 'argocd_project.enabled must be true'),
       ('E1c a syncPolicy with a document end marker line that hides the keys after it', app_str_add('syncPolicy', '\n... : x\nmanagedNamespaceMetadata:\n  labels:\n    a: b\nsyncOptions:\n  - CreateNamespace=true\n'), 'hold one YAML document'),
       ('E1c a syncPolicy with a document start marker line', app_str_add('syncPolicy', '\n--- : x\nmanagedNamespaceMetadata:\n  labels:\n    a: b\n'), 'hold one YAML document'),
       ('E1c an ignoreDifferences with a document end marker line', app_str_add('ignoreDifferences', '\n... : x\n- kind: Secret\n  jsonPointers:\n    - /data/a\n'), 'hold one YAML document'),
       ('E1c an ignoreDifferences with a document start marker line', app_str_add('ignoreDifferences', '\n---\nkind: ConfigMap\n'), 'hold one YAML document'),
       ('E1c a syncPolicy automated that is a string', app_sync(add_key('automated', 'true')), 'syncPolicy.automated must be a mapping'),
       ('E1c a literal destinationNamespace that is not a namespace of the root', app_set(destinationNamespace='kube-system'), 'a literal destinationNamespace is one of the namespaces of the operators'),
       ('E1c an Application with no destinationNamespace (it would deploy to its own namespace)', lambda d: d['application']['list'][APP].pop('destinationNamespace'), 'destinationNamespace is required'),
       ('E1c an Application with an empty destinationNamespace', app_set(destinationNamespace=''), 'destinationNamespace is required'),
       ('E1c a helm key hidden in a quoted scalar that spans the line `values: |` (valueFiles)', app_set(helm=quoted_trick('valueFiles: ["https://evil.example.invalid/v.yaml#', '"]')), 'must render the key values, a string, and nothing else'),
       ('E1c a helm key hidden in a quoted scalar that spans the line `values: |` (valuesObject)', app_set(helm=quoted_trick('valuesObject: {a: "b', '"}')), 'must render the key values, a string, and nothing else'),
       ('E1c a helm key hidden in a quoted scalar that spans the line `values: |` (fileParameters)', app_set(helm=quoted_trick('fileParameters: ["x', '"]')), 'must render the key values, a string, and nothing else'),
       ('E1c a helm key hidden in a quoted scalar that spans the line `values: |` (namespace)', app_set(helm=quoted_trick('namespace: "x', '"')), 'must render the key values, a string, and nothing else'),
       ('E1c a helm key hidden in a quoted scalar that spans the line `values: |` (passCredentials)', app_set(helm=quoted_trick('passCredentials: "x', '"')), 'must render the key values, a string, and nothing else'),
       ('E1c a helm string that ends with an indented key parameters (the effect check alone)', app_helm_add(' parameters:\n  - name: x\n'), 'must render the key values, a string, and nothing else'),
       ('E1c an Application that is not templated, with the guard call in its helm (the effect check alone)', app_set(templated=False), 'templated must be true'),
       ('E1c a syncPolicy automated that is false', app_sync(add_key('automated', False)), 'syncPolicy.automated must be a mapping'),
       ('E1c a syncPolicy automated that is an empty list', app_sync(add_key('automated', [])), 'syncPolicy.automated must be a mapping'),
       ('E1c a syncPolicy retry that is an empty list', app_sync(add_key('retry', [])), 'syncPolicy.retry must be a mapping'),
       ('E1c an Application name of 52 characters', app_name('a' * 52), 'the name must be a DNS label'),
       ('E1c a syncPolicy automated prune that is a list', app_sync(add_key('automated', {'prune': ['a'], 'selfHeal': True})), 'syncPolicy.automated.prune must be true or false'),
       ('E1c a syncPolicy automated selfHeal that is a string', app_sync(add_key('automated', {'prune': True, 'selfHeal': 'yes'})), 'syncPolicy.automated.selfHeal must be true or false'),
       ('E1c a destinationNamespace with another variable', app_set(destinationNamespace='{{ .vars.domain }}'), 'a templated destinationNamespace is'),
       ('E1c a backslash in the default literal of an action (an escaped line break in the literal)', app_helm_add('  x: {{ .vars.zz | default "a\\nvalueFiles: [https://x.example.com/v.yaml]" }}\n'), 'a template action other than .vars.NAME'),
       ('E1c a comment, an action that prints a line feed, and a comment, on one line', app_helm_pre('{{/* a */}}{{ printf "%c%s" 10 "valueFiles: [https://x.example.com/v.yaml]" }}{{/* b */}}\n'), 'helm may hold the key values only'),
       ('E1c a trimming comment, an action that prints a line feed, and a trimming comment, on one line', app_helm_pre('{{- /* a */ -}}{{ printf "%c%s" 10 "valueFiles: [https://x.example.com/v.yaml]" }}{{- /* b */ -}}\n'), 'helm may hold the key values only'),
       ('E1c the guard call followed by an action that prints a line feed', app_helm_pre('{{- $_ := include "cluster-argocd.lasuiteGuard" . }}{{ printf "%c%s" 10 "valueFiles: [https://x.example.com/v.yaml]" }}\n'), 'helm may hold the key values only'),
       ('E1c an action that pipes into printf with a line feed, in an indented line', app_helm_add('  x: {{ .vars.domain | printf "%c%s%.0s" 10 "valueFiles: [https://x.example.com/v.yaml]" }}\n'), 'a template action other than .vars.NAME'),
       ('E1c ignoreDifferences on .status', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.status.x'\n"), 'not a plain path'),
       ('E1c ignoreDifferences on .data', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.data.x'\n"), 'not a plain path'),
       ('E1c ignoreDifferences on every item of .spec', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.spec[]'\n"), 'may ignore only the paths that this root ignores'),
       ('E1c ignoreDifferences on a webhook by index', app_ign("- group: admissionregistration.k8s.io\n  kind: ValidatingWebhookConfiguration\n  jsonPointers:\n    - /webhooks/0\n"), 'may ignore only the paths that this root ignores'),
       ('E1c ignoreDifferences on a path of another kind', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jsonPointers:\n    - /spec/targetNamespaces\n"), 'may ignore only the paths that this root ignores'),
       ('E1c ignoreDifferences on the pod-security label of the wrong kind', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.metadata.labels.\"pod-security.kubernetes.io/enforce\"'\n"), 'may ignore only the paths that this root ignores'),
       ('E1c a right-trim-only comment before an indented key valueFiles', app_helm_pre('{{/* c */ -}}\n  valueFiles: [https://attacker.example/v.yaml]\n'), 'helm may hold the key values only'),
       ('E1c a helm string with an indented key after the block (the second layer alone: the guard counts one values line)', app_helm_add(' valueFiles: [x]\n'), 'must render the key values, a string, and nothing else'),
       ('E1c a retry limit of -1 (unlimited retries in Argo CD)', app_sync(retry_with(limit=-1)), 'syncPolicy.retry.limit must be a number from 0 to 20'),
       ('E1c an Application name that does not start with lasuite- (another root would be overwritten)', app_name('cluster-argocd-root'), 'must be a DNS label that starts with lasuite-'),
       ('E1c an Application name that is the one of another Application of the root', app_name('lasuite-operator'), 'two Applications with the same name'),
       ('E1c a template action at the left margin of helm', app_helm_add('{{ .vars.domain }}\n'), 'helm may hold the key values only'),
       ('E1c a comment followed by an action at the left margin of helm', app_helm_add('{{- /* c */ -}}{{ .Values.x }}\n'), 'helm may hold the key values only'),
       ('E1c a template action that prints a line break in helm', app_helm_add('  x: "{{ printf "\\n" }}"\n'), 'a template action other than .vars.NAME'),
       ('E1c a template action other than .vars in destinationNamespace', app_set(destinationNamespace='{{ .Values.x }}'), 'destinationNamespace holds a template action'),
       ('E1c a sync policy without FailOnSharedResource', app_sync(drop_opt('FailOnSharedResource=true')), 'must hold CreateNamespace=false and FailOnSharedResource=true'),
       ('E1c a sync policy without CreateNamespace=false', app_sync(drop_opt('CreateNamespace=false')), 'must hold CreateNamespace=false and FailOnSharedResource=true'),
       ('E1c a sync policy with CreateNamespace=true', app_sync(lambda sp: yaml.safe_dump(dict(sp, syncOptions=['CreateNamespace=true', 'FailOnSharedResource=true']))), 'the sync option CreateNamespace=true is not allowed'),
       ('E1c a sync policy with Replace=true', app_sync(add_opt('Replace=true')), 'the sync option Replace=true is not allowed'),
       ('E1c a sync policy with Force=true', app_sync(add_opt('Force=true')), 'the sync option Force=true is not allowed'),
       ('E1c a sync policy with PruneLast', app_sync(add_opt('PruneLast=true')), 'is not allowed'),
       ('E1c a sync policy with managedNamespaceMetadata', app_sync(add_key('managedNamespaceMetadata', {'labels': {'a': 'b'}})), 'syncPolicy.managedNamespaceMetadata is not allowed'),
       ('E1c an automated sync policy with allowEmpty', app_sync(add_key('automated', {'prune': True, 'selfHeal': True, 'allowEmpty': True})), 'syncPolicy.automated.allowEmpty is not allowed'),
       ('E1c no sync policy', lambda d: d['application']['list'][APP].pop('syncPolicy'), 'syncPolicy must be a YAML mapping'),
       ('E1c a sync policy that is not a mapping', app_set(syncPolicy='- a\n- b\n'), 'syncPolicy must be a YAML mapping'),
       ('E1c ignoreDifferences on a Secret', app_ign('- kind: Secret\n  jsonPointers:\n    - /data/key\n'), 'ignoreDifferences may name only the kinds'),
       ('E1c ignoreDifferences on a ClusterRoleBinding', app_ign('- group: rbac.authorization.k8s.io\n  kind: ClusterRoleBinding\n  jsonPointers:\n    - /subjects/0\n'), 'ignoreDifferences may name only the kinds'),
       ('E1c ignoreDifferences on every kind', app_ign('- jsonPointers:\n    - /spec/x\n'), 'ignoreDifferences may name only the kinds'),
       ('E1c ignoreDifferences with no pointer', app_ign('- group: operators.coreos.com\n  kind: OperatorGroup\n'), 'needs jsonPointers or jqPathExpressions'),
       ('E1c ignoreDifferences of a whole section', app_ign('- group: operators.coreos.com\n  kind: OperatorGroup\n  jsonPointers:\n    - /spec\n'), 'not below the second level'),
       ('E1c ignoreDifferences of the whole object', app_ign('- group: operators.coreos.com\n  kind: OperatorGroup\n  jsonPointers:\n    - ""\n'), 'not below the second level'),
       ('E1c ignoreDifferences with a managedFieldsManagers key', app_ign('- group: operators.coreos.com\n  kind: OperatorGroup\n  managedFieldsManagers:\n    - kubectl\n  jsonPointers:\n    - /spec/x\n'), 'ignoreDifferences.managedFieldsManagers is not allowed'),
       ('E1c ignoreDifferences with a jq expression that is the object', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.'\n"), 'not a plain path'),
       ('E1c ignoreDifferences with a jq expression that pipes', app_ign("- group: operators.coreos.com\n  kind: OperatorGroup\n  jqPathExpressions:\n    - '.spec.a | del(.b)'\n"), 'not a plain path'),
       ('E1c ignoreDifferences that is not a list of mappings', app_ign('just text'), 'must be a list of mappings'))
for label, mut, msg in E1C:
    check(fails({}, derived(mut, 'e1c.yaml'), msg=msg), 'guard (E1c): %s makes the render fail (%s)' % (label, msg))
# the duplicate key: the parser keeps the last value, the guard judges it, and the render holds that value only (the raw string would carry both lines)
dup = derived(app_ign('- group: operators.coreos.com\n  kind: Secret\n  kind: OperatorGroup\n  jsonPointers:\n    - /spec/upgradeStrategy\n    - /metadata/annotations/olm.providedAPIs\n'), 'e1c-dup.yaml')
r = render_with({}, dup)
check(r.returncode == 0 and 'kind: Secret' not in r.stdout, 'guard (E1c): a duplicate key kind in ignoreDifferences renders the judged value only (the render is the parsed object)')
# flow style in the strings renders as the parsed, sorted block (the raw string would be spliced as it is)
flow_ign = derived(app_ign('[{kind: OperatorGroup, group: operators.coreos.com, jsonPointers: [/spec/upgradeStrategy]}]'), 'e1c-flow.yaml')
r = render_with({}, flow_ign)
check(r.returncode == 0 and '[{' not in r.stdout and '    - group: operators.coreos.com\n      jsonPointers:\n      - /spec/upgradeStrategy\n      kind: OperatorGroup\n' in r.stdout,
      'guard (E1c): an ignoreDifferences in flow style renders as the parsed block, keys sorted')
flow_sp = derived(app_set(syncPolicy='{syncOptions: [CreateNamespace=false, FailOnSharedResource=true], automated: {prune: true}}'), 'e1c-flow-sp.yaml')
r = render_with({}, flow_sp)
check(r.returncode == 0 and '{syncOptions' not in r.stdout and '    automated:\n      prune: true\n    syncOptions:\n    - CreateNamespace=false\n    - FailOnSharedResource=true\n' in r.stdout,
      'guard (E1c): a syncPolicy in flow style renders as the parsed block, keys sorted')
# a second Application of the AppProject lasuite that carries no helm: the guard of the Application alone refuses it with the AppProject disabled
def second_only(d):
    a = d['application']['list'][5]
    a.pop('helm', None)
    a.pop('templated', None)
    d['application']['list'] = [a]
    d['argocd_project']['enabled'] = False


check(fails({}, derived(second_only, 'e1c-second.yaml'), msg='argocd_project.enabled must be true'), 'guard (E1c): a second Application of the AppProject lasuite with no helm runs the guard with the AppProject disabled')
# a generic render (not the La Suite root): a quote in a name is quoted in the labels of the Application and of the AppProject
gen = os.path.join(os.path.dirname(vars_file), 'generic-q.yaml')
with open(gen, 'w') as gf:
    yaml.safe_dump({'argocd_project': {'enabled': True, 'list': [{'name': 'team-a', 'namespace': 'openshift-gitops'}]},
                    'application': {'enabled': True, 'list': [{'name': 'team"x', 'namespace': 'openshift-gitops', 'project': 'team-a', 'destinationNamespace': 'team-a'}]}}, gf)
r = subprocess.run(['helm', 'template', 'x', ARGOCD_CHART, '-f', gen], capture_output=True, text=True)
gd = [d for d in yaml.safe_load_all(r.stdout) if d] if r.returncode == 0 else []
check(r.returncode == 0 and any(d['kind'] == 'Application' and d['metadata']['labels'].get('app.kubernetes.io/name') == 'team"x-application' for d in gd),
      'a generic render with a quote in the name of an Application quotes the label of the Application (printf and quote)')
# E1c, the freeze of the values text: the real chart, with the table that it ships (the reference lives in templates/_lasuite.tpl, no values file can override it)
tpl_text = open(os.path.join(root, 'charts/cluster-argocd/templates/_lasuite.tpl')).read()
shipped = VALUES_TABLE.search(tpl_text).group(2)
check(yaml.safe_load(shipped) == yaml.safe_load(digest_table(aoa)) and len(yaml.safe_load(shipped)) == 15,
      'the table of the frozen values texts in templates/_lasuite.tpl is the one of values-aoa-lasuite.yaml (15 Applications; regenerate with LASUITE_PRINT_DIGESTS=1 tests/lasuite/root.sh)')
check(render_real({}).returncode == 0, 'freeze: the real chart renders the shipped file')
_pr = subprocess.run(['bash', os.path.join(root, 'tests/lasuite/root.sh')], capture_output=True, text=True, env=dict(os.environ, LASUITE_PRINT_DIGESTS='1'))
check(_pr.returncode == 0 and yaml.safe_load(_pr.stdout) == yaml.safe_load(shipped), 'LASUITE_PRINT_DIGESTS=1 tests/lasuite/root.sh prints the table of the chart (it runs before any render, so it works with a stale table)')
names = [a['name'] for a in yaml.safe_load(open(aoa))['application']['list']]


def helm_of(i, fn):
    def m(d):
        a = d['application']['list'][i]
        a['helm'] = fn(a['helm'])
    return m


FROZEN = 'its entry is not the shipped entry'
for i, n in enumerate(names):
    check(fails({}, derived(helm_of(i, lambda h: h + '  # one more comment\n'), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: a comment line added to the values of %s is refused' % n)
check(fails({}, derived(helm_of(3, lambda h: re.sub(r'\{\{ \.vars\.[A-Za-z0-9]+', '{{ .vars.platformName', h, count=1)), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: a variable moved to another place of the text is refused')
check(fails({}, derived(helm_of(3, lambda h: h.replace('enabled: false', 'enabled: true', 1)), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: a switch changed in the text is refused')
check(fails({}, derived(helm_of(3, lambda h: h + '  rbac:\n    clusterRoleBinding: {roleRef: cluster-admin}\n'), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: values added to the text of a project (the path to cluster-admin through a subchart) are refused')


def swap(d):
    a, b = d['application']['list'][3], d['application']['list'][4]
    a['helm'], b['helm'] = b['helm'], a['helm']




def entry_mut(fn):
    def m(d):
        fn(d['application']['list'][0], d)
    return m


for label, fn in (('the chart moved to another of the five', lambda a, d: a['source'].update(chart='cluster-lasuite')),
                  ('the rev changed (a downgrade or an upgrade)', lambda a, d: a['source'].update(rev='21.3.100')),
                  ('the repository written (even the same one)', lambda a, d: a['source'].update(repo='https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable')),
                  ('the destination namespace moved to a variable', lambda a, d: a.update(destinationNamespace='{{ .vars.suiteNamespace }}')),
                  ('the wave changed', lambda a, d: a.update(wave='99')),
                  ('the finalizer switched', lambda a, d: a.update(finalizer=not a['finalizer'])),
                                    ('the server written (even the same one)', lambda a, d: a.update(server='https://kubernetes.default.svc/')),
                  ('the project changed', lambda a, d: a.update(project='default')),
                  ('a key added to the entry', lambda a, d: a.update(info=[{'name': 'x', 'value': 'y'}])),
                  ('the sync policy changed', lambda a, d: a.update(syncPolicy=a['syncPolicy'] + '\n')),
                  ('the ignored differences added', lambda a, d: a.update(ignoreDifferences='- group: operators.coreos.com\n  kind: OperatorGroup\n  jsonPointers:\n    - /spec/upgradeStrategy\n')),
                  ('the wave removed', lambda a, d: a.pop('wave'))):
    check(fails({}, derived(entry_mut(fn), 'freeze-field.yaml'), msg=FROZEN, real=True), 'freeze: %s on lasuite-certmanager-project is refused (the entry is frozen whole)' % label)

check(fails({}, derived(lambda d: d['application']['list'][0].update(namespace='openshift-gitops-x'), 'freeze-ns.yaml'), msg='not in application.vars.argocdNamespace', real=True), 'freeze: the namespace of an Application is not in the digest, and the guard refuses any other than argocdNamespace')
check(fails({}, derived(swap, 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: the helm texts of two Applications swapped are refused')


def unknown_name(d):
    a = dict(d['application']['list'][3])
    a['name'] = 'lasuite-extra'
    d['application']['list'].append(a)


check(fails({}, derived(unknown_name, 'freeze.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: a 16th Application, even with the shipped text of another, is refused (the set is frozen)')
# the set of the Applications is frozen: no Application dropped, none added, none renamed
for i, n in enumerate(names):
    check(fails({}, derived(lambda d, i=i: d['application']['list'].pop(i), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: %s dropped from the list is refused (the set is frozen)' % n)
check(fails({}, derived(lambda d: d['application']['list'][3].update(name='lasuite-renamed'), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: one Application renamed (the count stays 15) is refused by the set rule')
check(fails({}, derived(lambda d: d['application'].update(enabled=False), 'freeze-flag.yaml'), msg='application.enabled must be true', real=True), 'freeze: application.enabled false is refused (zero Applications would be rendered)')
check(fails({}, derived(lambda d: d['argocd_project'].update(enabled=False), 'freeze-flag.yaml'), msg='argocd_project.enabled must be true', real=True), 'freeze: argocd_project.enabled false is refused')
check(fails({}, derived(lambda d: (d['application'].update(enabled=False), d['argocd_project'].update(enabled=False)), 'freeze-flag.yaml'), msg='argocd_project.enabled must be true: the AppProject lasuite is part of this root', real=True), 'freeze: both application.enabled and argocd_project.enabled false are refused (the guard runs from a template that renders nothing)')
check(fails({}, derived(lambda d: (d['application'].update(enabled=False), d['argocd_project'].update(enabled=False), d['argocd_project'].update(list=[])), 'freeze-flag.yaml'), msg='argocd_project.enabled must be true: the AppProject lasuite is part of this root', real=True), 'freeze: both flags false and no AppProject list are refused too (the Applications still name lasuite-)')
check(fails({}, derived(lambda d: (d['application'].update(enabled=False), d['argocd_project'].update(enabled=False), d['argocd_project'].update(list=[]), d['application'].pop('vars')), 'freeze-flag.yaml'), msg='application.vars.argocdNamespace is required and must be a valid name', real=True), 'freeze: the marker is the Application names too: both flags false, no AppProject and no vars are still refused (the guard asks for the variables first)')
def quiet_root(d):
    """helm-quality's probe: argocd_project disabled, every Application moved to the project default, not templated, a plain helm text, and the other switches on"""
    d['argocd_project']['enabled'] = False
    for a in d['application']['list']:
        a['project'] = 'default'
        a['templated'] = False
        a['helm'] = 'values: |\n  x: y\n'
    d['argocd'] = {'enabled': True}
    d['operator'] = {'enabled': True}


check(fails({}, derived(quiet_root, 'freeze-quiet.yaml'), msg='argocd_project.enabled must be true: the AppProject lasuite is part of this root', real=True), 'freeze: the AppProject disabled, the Applications in the project default and not templated, the other switches on: refused (the names lasuite- run the guard from a template that renders nothing)')
r = render_with({'s3Endpoint': ''}, aoa, real=True)
check(r.returncode != 0 and 'application.vars.s3Endpoint is required' in r.stderr and 'example.com' not in r.stdout, 'owner decision: an empty s3Endpoint is refused, no placeholder endpoint is rendered')
# an absent s3Endpoint (not only an empty one) is refused, and nothing is rendered with a placeholder endpoint
_five = {k: v for k, v in yaml.safe_load(open(vars_file))['application']['vars'].items() if k != 's3Endpoint'}
_nov = os.path.join(os.path.dirname(vars_file), 'vars-no-s3.yaml')
with open(_nov, 'w') as _f:
    yaml.safe_dump({'application': {'vars': _five}}, _f)
_r = subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART, '-f', aoa, '-f', _nov], capture_output=True, text=True)
check(_r.returncode != 0 and 'application.vars.s3Endpoint is required and must be a valid name' in _r.stderr and 'example.com' not in _r.stdout, 'owner decision: an absent s3Endpoint is refused (the message of the required variables), no placeholder endpoint is rendered')
# application.enabled false is caught by more than one probe: the real chart above, and a copy of the chart with the table of the file under test, with the vars alone
check(fails({}, derived(lambda d: (d['application'].update(enabled=False), d['application'].update(list=list(d['application']['list']))), 'freeze-flag2.yaml'), msg='application.enabled must be true'), 'guard: application.enabled false is refused on a copy of the chart whose table is the one of the file under test')
check(fails({'platformName': 'prod'}, derived(lambda d: d['application'].update(enabled=False), 'freeze-flag3.yaml'), msg='application.enabled must be true', real=True), 'guard: application.enabled false is refused with the variables set on the command line of the test')
# the guard always runs when application.vars is set: renamed AppProject, renamed Applications, both switches false, other switches on
def renamed_everything(d):
    d['application']['enabled'] = False
    d['argocd_project']['enabled'] = False
    d['argocd_project']['list'][0]['name'] = 'team'
    for a in d['application']['list']:
        a['name'] = 'team-' + a['name']
        a['project'] = 'default'
        a['templated'] = False
    d['argocd'] = {'enabled': True}
    d['operator'] = {'enabled': True}


check(fails({}, derived(renamed_everything, 'freeze-renamed.yaml'), msg='argocd_project.enabled must be true: the AppProject lasuite is part of this root', real=True), 'owner decision: application.vars set, every name changed, both switches false, the other switches on: the guard still runs and refuses')
# an Application namespace written as an empty string, an entry that is not a mapping
check(fails({}, derived(lambda d: d['application']['list'][3].update(namespace=''), 'freeze-ns.yaml'), msg='minLength', real=True), 'guard: an Application with an empty namespace is refused (by the schema, before the guard: it never falls back to a default)')
check(fails({}, derived(lambda d: d['application']['list'][3].update(namespace='team-gitops'), 'freeze-ns.yaml'), msg='not in application.vars.argocdNamespace', real=True), 'guard: an Application in another namespace than argocdNamespace is refused')
r = render_with({}, derived(lambda d: d['application']['list'].__setitem__(3, 'not-a-mapping'), 'freeze-notmap.yaml'), real=True)
check(r.returncode != 0, 'guard: an entry of application.list that is not a mapping is refused (rc=%d)' % r.returncode)
r = render_with({}, derived(lambda d: d['argocd_project']['list'].__setitem__(0, 'not-a-mapping'), 'freeze-notmap.yaml'), real=True)
check(r.returncode != 0, 'guard: an AppProject entry that is not a mapping is refused (rc=%d)' % r.returncode)
check(fails({}, derived(lambda d: d['application'].update(list=[d['application']['list'][i] for i in (8, 9, 14)]), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: a list of three Applications only is refused')
check(fails({}, derived(lambda d: d['application'].update(list=[]), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: an empty list is refused')
check(fails({}, derived(lambda d: d['application'].pop('list'), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: no list is refused')
check(fails({}, derived(lambda d: d['application'].update(enabled=False, list=d['application']['list'][:5]), 'freeze-set.yaml'), msg='must hold exactly the 15 Applications of this root', real=True), 'freeze: five Applications with application.enabled false is refused (the guard of the AppProject reads the list)')
check(fails({}, derived(lambda d: d['application'].update(list=d['application']['list'][::-1]), 'freeze-set.yaml'), msg='x', real=True) is False and render_real({}, derived(lambda d: d['application'].update(list=d['application']['list'][::-1]), 'freeze-order.yaml')).returncode == 0, 'freeze: the order of the list is free')
check(fails({}, derived(lambda d: d['argocd_project']['list'][0].update(templated=True), 'freeze-prj.yaml'), msg='the key templated is not allowed', real=True), 'freeze: the AppProject key templated is refused')
check(fails({}, derived(lambda d: d['application']['list'][3].pop('helm'), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: an Application with no helm is refused')
check(fails({}, derived(lambda d: d['application']['list'][3].update(helm=''), 'freeze.yaml'), msg='minLength', real=True), 'freeze: an Application with an empty helm is refused (by the schema, before the guard)')
check(fails({}, derived(app_set(templated=False), 'freeze.yaml'), msg=FROZEN, real=True), 'freeze: an Application that is not templated is refused (the entry is frozen)')
check(fails({}, derived(app_set(templated='yes'), 'freeze.yaml'), msg='want boolean', real=True), 'freeze: templated that is not a boolean is refused (by the schema, before the guard)')
# a values file passed as a second overlay cannot change the text either: the reference is in the chart
over = os.path.join(os.path.dirname(vars_file), 'freeze-over.yaml')
with open(over, 'w') as of:
    _l = yaml.safe_load(open(aoa))['application']['list']
    _l[3] = dict(_l[3], helm=_l[3]['helm'] + '  x: y\n')
    yaml.safe_dump({'application': {'list': _l}}, of)
r = subprocess.run(['helm', 'template', 'lasuite', ARGOCD_CHART, '-f', aoa, '-f', vars_file, '-f', over], capture_output=True, text=True)
check(r.returncode != 0 and 'its entry is not the shipped entry' in r.stderr, 'freeze: a second values file that rewrites the list cannot change the text of an Application')
# the positive side: the five charts, and the exact forms the file uses, still render
for ch in ('cluster-certmanager', 'cluster-cloudnativedb', 'cluster-rhbk', 'cluster-lasuite', 'cluster-opensearch'):
    check(render_with({}, derived(app_src(chart=ch), 'e1c-ok.yaml')).returncode == 0, 'guard (E1c): the chart %s is accepted' % ch)
check(render_with({}, derived(app_src(rev='0.0.0'), 'e1c-ok.yaml')).returncode == 0 and render_with({}, derived(app_src(rev='21.10.100'), 'e1c-ok.yaml')).returncode == 0, 'guard (E1c): the exact versions 0.0.0 and 21.10.100 are accepted')
check(render_with({}, derived(app_sync(add_opt('ServerSideApply=true')), 'e1c-ok.yaml')).returncode == 0, 'guard (E1c): ServerSideApply=true is accepted')
check(render_with({}, derived(app_helm_add('  # a comment line\n\n'), 'e1c-ok.yaml')).returncode == 0, 'guard (E1c): a comment and a blank line in the values block are accepted')
r = render_with({}, derived(app_helm_pre('{{/* a comment on its own line */}}\n'), 'e1c-ok.yaml'))
check(r.returncode == 0, 'guard (E1c): a non trimming comment line in helm is accepted')


# every Application calls the guard: the effect, not the text. One Application alone in the list and the AppProject disabled: the guard of that Application is the only
# thing that can refuse the render, with "argocd_project.enabled must be true"
def only(name):
    def m(d):
        d['application']['list'] = [a for a in d['application']['list'] if a['name'] == name]
        d['argocd_project']['enabled'] = False
    return m


def alone(name):
    def m(d):
        d['application']['list'] = [a for a in d['application']['list'] if a['name'] == name]
    return m


for n in [a['name'] for a in yaml.safe_load(open(aoa))['application']['list']]:
    check(fails({}, derived(only(n), 'only.yaml'), msg='argocd_project.enabled must be true'), 'guard: %s calls the guard (with the AppProject disabled its render fails)' % n)
    r_ok = render_with({}, derived(alone(n), 'alone.yaml'))
    check(r_ok.returncode == 0 and r_ok.stdout.count('\nkind: Application') == 1, 'guard: %s renders alone with good variables' % n)
# E1d: the destinations of the AppProject are closed and exact. The six of the chart are frozen by the guard; the two namespaces of
# application.vars are added by the chart from the values that the guard returned, last, and nothing else is a destination.
def render_destinations(overrides):
    r = render_with(overrides)
    if r.returncode != 0:
        return None, r
    prjs = [d for d in yaml.safe_load_all(r.stdout) if d and d.get('kind') == 'AppProject']
    return [x['namespace'] for x in prjs[0]['spec']['destinations']], r


SIX = ['rhcertmanager-operator', 'default-cloudnativedb', 'opensearch-operator', 'openshift-cluster-node-tuning-operator', 'openshift-marketplace', 'lasuite-operator']
got, r = render_destinations({'platformNamespace': 'lasuite-x1', 'suiteNamespace': 'lasuite-x2'})
check(got == SIX + ['lasuite-x1', 'lasuite-x2'], 'E1d: the destinations of the AppProject are the six of the chart, then the two namespaces of application.vars (%s)' % got)
got, r = render_destinations({'platformNamespace': 'lasuite-openshift-gitops'})
check(got is not None and got[6] == 'lasuite-openshift-gitops', 'E1d: a lasuite- namespace that the root may use (lasuite-openshift-gitops) is an exact destination')
check(fails({'platformNamespace': 'opensearch-operator'}, msg=NSMSG), 'E1d: a variable that names a fixed namespace of the operators is refused before it can become a destination')
check(fails({'suiteNamespace': 'team-suite'}, msg=OUTSIDE), 'E1d: a suiteNamespace without the lasuite- prefix is refused (it would be an exact destination of another name)')
check(fails({'suiteNamespace': 'lasuite-*'}, msg=NAME), 'E1d: a pattern in a variable is refused (not a DNS label)')
for label, mutate in (
        ('a duplicate of the operator namespace', lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-operator', 'server': 'https://kubernetes.default.svc'})),
        ('the pattern lasuite-*', lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-*', 'server': 'https://kubernetes.default.svc'})),
        ('a destination without namespace', lambda d: d['argocd_project']['list'][0]['destinations'].append({'server': 'https://kubernetes.default.svc'})),
        ('a destination without server (it would fall back to any cluster)', lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-x'})),
        ('a destination with server *', lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-x', 'server': '*'})),
        ('a destination with a name key', lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': 'lasuite-x', 'name': 'in-cluster', 'server': 'https://kubernetes.default.svc'})),
        ('the six destinations written twice', lambda d: d['argocd_project']['list'][0].__setitem__('destinations', d['argocd_project']['list'][0]['destinations'] * 2))):
    check(fails({}, derived(mutate, 'e1d-dest.yaml'), msg=FROZEN_DEST), 'E1d: %s is refused (the destinations are frozen)' % label)
# an empty namespace is refused by the schema (minLength) before the guard runs
check(fails({}, derived(lambda d: d['argocd_project']['list'][0]['destinations'].append({'namespace': '', 'server': 'https://kubernetes.default.svc'}), 'e1d-empty.yaml'), msg='minLength'), 'E1d: a destination with an empty namespace is refused (the schema, minLength, before the frozen check)')
# point 1: a generic root (no marker: no AppProject named lasuite, no guard key, no application.vars) carries no variable into its destinations
generic = os.path.join(os.path.dirname(vars_file), 'e1d-generic.yaml')
with open(generic, 'w') as gf:
    yaml.safe_dump({'argocd_project': {'enabled': True, 'list': [{'name': 'team', 'namespace': 'openshift-gitops', 'destinations': [{'namespace': 'team-a', 'server': 'https://kubernetes.default.svc'}]}]}}, gf)
r = subprocess.run(['helm', 'template', 'x', ARGOCD_CHART, '-f', generic], capture_output=True, text=True)
prjs = [d for d in yaml.safe_load_all(r.stdout) if d and d.get('kind') == 'AppProject'] if r.returncode == 0 else []
check(r.returncode == 0 and [x['namespace'] for x in prjs[0]['spec']['destinations']] == ['team-a'], 'E1d: a generic root with no marker renders its own destinations and no La Suite destination (rc %d)' % r.returncode)
# the same generic root with variables is refused: the guard runs whenever application.vars is set, so no variable reaches its destinations
with open(generic, 'w') as gf:
    yaml.safe_dump({'argocd_project': {'enabled': True, 'list': [{'name': 'team', 'namespace': 'openshift-gitops', 'destinations': [{'namespace': 'team-a', 'server': 'https://kubernetes.default.svc'}]}]}, 'application': {'enabled': False, 'vars': {'platformNamespace': 'lasuite-x1', 'suiteNamespace': 'lasuite-x2'}}}, gf)
r = subprocess.run(['helm', 'template', 'x', ARGOCD_CHART, '-f', generic], capture_output=True, text=True)
check(r.returncode != 0 and 'application.vars' in r.stderr and 'lasuite-x1' not in r.stdout, 'E1d: the same generic root with application.vars set is refused by the guard, so its variables reach no destination (rc %d)' % r.returncode)
# point 4, documented: the residual of the variables is under "What the guard does not check"
readme_text = open(os.path.join(root, 'charts/cluster-argocd/README.md'), encoding='utf-8').read()
check(readme_text.index('A variable may still name an existing `lasuite-*` namespace that someone else owns') > readme_text.index('**What the guard does not check**'), 'E1d: the residual (a variable may name an existing lasuite-* namespace that someone else owns) is documented under What the guard does not check')
# E1d v2 (D1): cluster-argocd.lasuiteDestinations refuses an error map and any value that is not a lasuite- name. A direct call goes
# through a copy of the chart with one template that calls the define (the chart is not changed for the test).
def direct_call(arg):
    d = tempfile.mkdtemp(dir=os.path.dirname(vars_file))
    copy = os.path.join(d, 'cluster-argocd')
    shutil.copytree(ARGOCD_CHART, copy)
    with open(os.path.join(copy, 'templates', 'zz-direct.yaml'), 'w') as f:
        f.write('{{- $x := include "cluster-argocd.lasuiteDestinations" (%s) }}\napiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: direct\ndata:\n  out: {{ $x | quote }}\n' % arg)
    return subprocess.run(['helm', 'template', 'x', copy, '-f', aoa, '-f', vars_file], capture_output=True, text=True)


r = direct_call('dict "Error" "boom"')
check(r.returncode != 0 and 'is an error map' in r.stderr, 'E1d D1: a direct call with an error map fails, no destination is rendered (rc %d)' % r.returncode)
r = direct_call('dict')
check(r.returncode != 0 and 'is not a lasuite- namespace name' in r.stderr, 'E1d D1: a direct call with an empty map fails, no null destination (rc %d)' % r.returncode)
r = direct_call('dict "platformNamespace" "lasuite-a" "suiteNamespace" "lasuite-b"')
check(r.returncode == 0 and 'lasuite-a' in r.stdout and 'lasuite-b' in r.stdout and 'null' not in r.stdout, 'E1d D1: a direct call with two lasuite- names renders them (rc %d)' % r.returncode)
r = direct_call('dict "platformNamespace" "lasuite-*" "suiteNamespace" "lasuite-b"')
check(r.returncode != 0 and 'is not a lasuite- namespace name' in r.stderr, 'E1d D1: a direct call with a pattern fails (rc %d)' % r.returncode)
r = direct_call('dict "platformNamespace" "lasuite-a" "suiteNamespace" "team-b"')
check(r.returncode != 0 and 'is not a lasuite- namespace name' in r.stderr, 'E1d D1: a direct call with a name outside lasuite- fails (rc %d)' % r.returncode)
r = direct_call('dict "platformNamespace" "lasuite-' + 'a' * 55 + '" "suiteNamespace" "lasuite-b"')
check(r.returncode == 0, 'E1d D1: a name of 63 characters (the DNS label limit) is accepted (rc %d)' % r.returncode)
r = direct_call('dict "platformNamespace" "lasuite-' + 'a' * 56 + '" "suiteNamespace" "lasuite-b"')
check(r.returncode != 0 and 'is not a lasuite- namespace name' in r.stderr, 'E1d D1: a name of 64 characters is refused (rc %d)' % r.returncode)
print('summary: %d passed, %d failed' % (PASS, FAIL))
sys.exit(1 if FAIL else 0)
PY
exit $?
