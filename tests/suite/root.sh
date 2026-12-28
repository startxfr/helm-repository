#!/usr/bin/env bash
# Tests of the La Suite root of chart suite (root.enabled true): helm and python3 with PyYAML, no cluster, no network.
#   1. the input validation of root and root.vars (templates/_root.tpl and values.schema.json): each refusal is one helm template
#      that must fail with its message, each valid value must render;
#   2. the shape of the rendered root: one AppProject lasuite and 15 Applications in argocdNamespace, the destinations, roles and
#      sourceRepos of the AppProject, the sync policy, the sync waves, the RHBK subscription (v26.6.10-opr.1);
#   3. the children that the root renders from the valuesObject of each Application (cluster-certmanager, cluster-cloudnativedb,
#      cluster-opensearch, cluster-rhbk, and chart suite, which runs the five children of the root): the namespaces are
#      enrolled for the operator (RoleBinding lsn-operator-tenant, labels), and no Secret, expose annotation, dockercfg or other
#      binding of the operator ServiceAccount appears.
# Usage: tests/suite/root.sh            (SUITE_TEST_CHARTS=<directory> runs it on another charts/ directory, see below)
# The subcharts are not committed (charts/*/charts is ignored) and helm dependency build needs the network. Without network, copy
# charts/ into a temporary directory, add the subcharts of each chart there, and point SUITE_TEST_CHARTS at that copy:
#   d=$(mktemp -d); cp -r charts "$d/charts"
#   for c in suite cluster-certmanager cluster-cloudnativedb cluster-opensearch cluster-rhbk cluster-lasuite; do
#     mkdir -p "$d/charts/$c/charts" && cp -r charts/project charts/operator "$d/charts/$c/charts/"; done
#   SUITE_TEST_CHARTS="$d/charts" tests/suite/root.sh; rm -rf "$d"
# cluster-opensearch also needs its upstream subchart opensearch-operator (helm dependency build): without it its four Applications
# do not render, and the checks that need every render FAIL. Needs helm 3.13 or newer and python3 with PyYAML. helm template is given
# --kube-version 1.33.0: without a cluster helm assumes 1.27.0, and chart suite requires 1.33.0 or newer.
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHARTS=${SUITE_TEST_CHARTS:-$ROOT/charts}
CHART=$CHARTS/suite
if ! command -v helm >/dev/null 2>&1; then
  # a CI run (CI set) without helm is a failure, never a pass
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
hv=$(helm version --template '{{.Version}}' 2>/dev/null | sed 's/^v//')
if [[ -z "$hv" || "$(printf '%s\n3.13.0\n' "$hv" | sort -V | head -1)" != "3.13.0" ]]; then
  echo "FAIL the test needs helm 3.13.0 or newer, found: ${hv:-none}"; exit 1
fi
python3 -c 'import yaml' 2>/dev/null || { echo "FAIL python3 with PyYAML is required"; exit 1; }
# every subchart that a chart declares in its Chart.yaml dependencies must be under charts/<chart>/charts (a copy, or helm dependency build)
missing=$(python3 -c '
import glob, os, sys, yaml
charts = sys.argv[1]
bad = []
for c in ["suite", "cluster-certmanager", "cluster-cloudnativedb", "cluster-opensearch", "cluster-rhbk", "cluster-lasuite"]:
    deps = (yaml.safe_load(open(os.path.join(charts, c, "Chart.yaml"))) or {}).get("dependencies") or []
    for d in deps:
        if not glob.glob(os.path.join(charts, c, "charts", d["name"] + "*")):
            bad.append(c + "/" + d["name"])
print(" ".join(bad))' "$CHARTS")
[[ -z "$missing" ]] || { echo "FAIL subcharts missing under $CHARTS (see the header: copy them, or helm dependency build): $missing"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

# the variables of a valid root, as YAML text (a value that needs quotes is quoted where it is used)
declare -A GOOD=([domain]=example.com [platformNamespace]=lasuite-platform [suiteNamespace]=lasuite-suite
  [platformName]=platform [s3SecretName]=lasuite-s3 [s3Endpoint]=https://s3.example.com [argocdNamespace]=openshift-gitops [cnpgSource]=certified-operators [s3Region]=us-east-1 [bucketPrefix]=lasuite)
rep() { printf "$1%.0s" $(seq "$2"); }   # rep TEXT N: TEXT repeated N times (TEXT has no % and no escape)
L60=$(rep a 60)

# case_file [ARGS]: a values file of the root, from the good variables. ARGS: name=YAML sets a variable, -name removes it,
# +YAML appends a top-level block, @off sets root.enabled false, @enabled=YAML sets it to a literal, @key=YAML adds a key of root
case_file() {
  local f k o enabled=true x
  local -A v=()
  local -a rootkeys=()
  f=$(mktemp "$T/case.XXXXXX.yaml")
  for k in "${!GOOD[@]}"; do v[$k]=${GOOD[$k]}; done
  for o in "$@"; do
    case $o in
      @off) enabled=false ;;
      @enabled=*) enabled=${o#@enabled=} ;;
      @key=*) rootkeys+=("${o#@key=}") ;;
      +*) ;;
      -*) unset "v[${o#-}]" ;;
      *) v[${o%%=*}]=${o#*=} ;;
    esac
  done
  { printf 'root:\n  enabled: %s\n' "$enabled"
    for x in "${rootkeys[@]}"; do printf '  %s\n' "$x"; done
    printf '  vars:\n'
    for k in "${!v[@]}"; do printf '    %s: %s\n' "$k" "${v[$k]}"; done
    for o in "$@"; do [[ $o == +* ]] && printf '%s\n' "${o#+}"; done
  } > "$f"
  printf '%s' "$f"
}
# raw TEXT: a values file made of TEXT
raw() { local f; f=$(mktemp "$T/raw.XXXXXX.yaml"); printf '%s\n' "$1" > "$f"; printf '%s' "$f"; }
# render FILE: helm template of the root, the output in OUT and the exit code in RC
render() { OUT=$(helm template x "$CHART" --kube-version 1.33.0 -f "$1" 2>&1); RC=$?; }
# _refuse LABEL FRAGMENT FORBIDDEN ARGS: the render fails and its message holds FRAGMENT, and not FORBIDDEN (when set)
_refuse() {
  local label=$1 frag=$2 forbidden=$3 f
  shift 3
  f=$(case_file "$@"); render "$f"
  if [[ $RC -ne 0 && $OUT == *"$frag"* && ( -z $forbidden || $OUT != *"$forbidden"* ) ]]; then
    ok "$label"
  else
    bad "$label (rc=$RC: $(printf '%s\n' "$OUT" | grep -v -E '^WARNING|^$' | head -1 | cut -c1-220))"
  fi
}
refuse()       { _refuse "$1" "$2" "" "${@:3}"; }
refuse_quiet() { _refuse "$1" "$2" "$3" "${@:4}"; }
# refuse_text LABEL FRAGMENT TEXT: as refuse, for a whole values file given as text
refuse_text() {
  local f; f=$(raw "$3"); render "$f"
  if [[ $RC -ne 0 && $OUT == *"$2"* ]]; then ok "$1"; else bad "$1 (rc=$RC)"; fi
}
# accept LABEL ARGS: the render succeeds and holds 15 Applications
accept() {
  local label=$1 f; shift
  f=$(case_file "$@"); render "$f"
  if [[ $RC -eq 0 && $(grep -c '^kind: Application$' <<<"$OUT") -eq 15 ]]; then ok "$label"; else bad "$label (rc=$RC)"; fi
}

echo "== the root block"
accept "the valid root renders the AppProject and its 15 Applications"
f=$(raw 'root:
  enabled: false')
render "$f"
if [[ $RC -eq 0 ]] && ! grep -q '^kind:' <<<"$OUT"; then ok "the root off renders no object"; else bad "the root off renders an object (rc=$RC)"; fi
refuse "the root off with variables is refused (the render would prune the Applications)" "root.vars is set while root.enabled is not true" @off
refuse_text "root.enabled as a string is refused" "want boolean" 'root:
  enabled: "true"
  vars:
    domain: example.com'
refuse "an unknown key of root is refused (the schema)" "'extra' not allowed" '@key=extra: 1'
refuse_text "root as a boolean is refused" "got boolean, want object" 'root: true'
refuse_text "root.vars as a string is refused" "got string, want object" 'root:
  enabled: true
  vars: text'
refuse_text "a root with no vars is refused" "root.vars must be set when root.enabled is true" 'root:
  enabled: true'
refuse "the root with operator enabled is refused" "operator.enabled must be false" '+operator:
  enabled: true'
refuse "the root with suite enabled is refused" "suite.enabled must be false" '+suite:
  enabled: true'
refuse "the root with project enabled as the string true is refused" "want boolean" '+project:
  enabled: "true"'

echo "== the variables: names and types"
refuse "a variable without the lasuite- prefix is refused (platformNamespace)" "must start with lasuite-" platformNamespace=platform-x
refuse "a variable without the lasuite- prefix is refused (suiteNamespace)" "must start with lasuite-" suiteNamespace=istio-system
refuse "the Suite namespace equal to the platform namespace is refused" "must be two different namespaces" suiteNamespace=lasuite-platform
refuse "an unknown variable is refused" "is not a variable of the La Suite root" extraVar=value
refuse "namespacePrefix is no longer a variable" "is not a variable of the La Suite root" namespacePrefix=lasuite-
refuse "operatorNamespace is no longer a variable (a fixed literal)" "is not a variable of the La Suite root" operatorNamespace=lasuite-operator
refuse "an undeclared variable holding a quote is refused as undeclared" "is not a variable of the La Suite root" 'someOtherVar="a\"b"'
refuse "a number for platformName is refused (a string is required)" "got number, want string" platformName=123
refuse "a boolean for platformName is refused (a string is required)" "got boolean, want string" platformName=true
echo "== the ten variables have no default: a forgotten one fails the render"
refuse "a forgotten domain fails the render (no placeholder)" "domain is required" -domain
refuse "a forgotten platformNamespace fails the render (no placeholder)" "platformNamespace is required" -platformNamespace
refuse "a forgotten suiteNamespace fails the render (no placeholder)" "suiteNamespace is required" -suiteNamespace
refuse "a forgotten platformName fails the render (no placeholder)" "platformName is required" -platformName
refuse "a forgotten s3SecretName fails the render (no placeholder)" "s3SecretName is required" -s3SecretName
refuse "a forgotten s3Endpoint fails the render (no placeholder)" "s3Endpoint is required" -s3Endpoint
refuse "a forgotten argocdNamespace fails the render (no default: a namespace the root would not manage)" "argocdNamespace is required" -argocdNamespace
refuse "a forgotten cnpgSource fails the render (no default)" "cnpgSource is required" -cnpgSource
refuse "a forgotten bucketPrefix fails the render (no default)" "bucketPrefix is required" -bucketPrefix
refuse "a forgotten s3Region fails the render (no default)" "s3Region is required" -s3Region
refuse "application at the top level of the values is refused (the variables go under root.vars)" "application and argocd_project are not values of chart suite" '+application: {list: []}'
refuse "argocd_project at the top level of the values is refused (the variables go under root.vars)" "application and argocd_project are not values of chart suite" '+argocd_project: {list: []}'
refuse "a root without s3Endpoint is refused" "s3Endpoint is required" -s3Endpoint
for k in platformNamespace suiteNamespace argocdNamespace platformName domain s3SecretName; do
  refuse "an empty $k is refused" "$k is required and must be a valid name" "$k=\"\""
done
refuse "an empty s3Endpoint is refused (no placeholder endpoint)" "s3Endpoint is required and must be a valid name" 's3Endpoint=""'
refuse "a root without argocdNamespace is refused" "argocdNamespace is required" -argocdNamespace
refuse "platformName with an upper case letter is refused" "platformName is required and must be a valid name" platformName=Prod
refuse "platformName with an underscore is refused" "platformName is required and must be a valid name" platformName=x_y
refuse "platformName with a dot is refused" "platformName is required and must be a valid name" platformName=a.b
refuse "platformName of 64 characters is refused" "platformName is required and must be a valid name" platformName="$(rep a 64)"
refuse "a domain with an upper case letter and an underscore is refused" "domain is required and must be a valid name" domain=Bad_Domain
refuse "a domain without a top level domain is refused" "domain is required and must be a valid name" domain=localhost
refuse_quiet "an s3SecretName with an underscore is refused, the value is not printed" "s3SecretName is required and must be a valid name" Bad_Name s3SecretName=Bad_Name
refuse "an s3SecretName with two dots is refused" "s3SecretName is required and must be a valid name" 's3SecretName=a..b'
refuse "argocdNamespace with an upper case letter is refused" "argocdNamespace is required and must be a valid name" argocdNamespace=Team

echo "== the variables: printable ASCII, quotes, braces, backslash"
refuse "bucketPrefix with a line feed is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\nb"'
refuse "bucketPrefix with a tab is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\tb"'
refuse "bucketPrefix with a space is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a b"'
refuse "bucketPrefix with a NEL (U+0085) is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\u0085b"'
refuse "bucketPrefix with a LS (U+2028) is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\u2028b"'
refuse "bucketPrefix with a PS (U+2029) is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\u2029b"'
refuse "bucketPrefix with a non ASCII letter is refused (printable ASCII)" "printable ASCII" 'bucketPrefix="a\u00e9b"'
refuse "a required variable with a space is refused (printable ASCII)" "printable ASCII" 'domain="example .com"'
refuse "bucketPrefix with a double quote is refused" "holds a quote, a brace or a backslash" 'bucketPrefix="a\"b"'
refuse "bucketPrefix with a single quote is refused" "holds a quote, a brace or a backslash" "bucketPrefix=\"a'b\""
refuse "bucketPrefix with a backtick is refused" "holds a quote, a brace or a backslash" 'bucketPrefix="a`b"'
refuse "bucketPrefix with an opening brace is refused" "holds a quote, a brace or a backslash" 'bucketPrefix="a{b"'
refuse "bucketPrefix with a closing brace is refused" "holds a quote, a brace or a backslash" 'bucketPrefix="a}b"'
refuse "bucketPrefix with a backslash is refused" "holds a quote, a brace or a backslash" 'bucketPrefix="a\\b"'
refuse "platformName with a double quote is refused" "holds a quote, a brace or a backslash" 'platformName="a\"b"'

echo "== the variables: lengths"
refuse "a domain of 245 characters is refused" "domain is longer than 244" domain="$L60.$L60.$L60.$(rep b 58).com"
accept "a domain of 244 characters is accepted" domain="$L60.$L60.$L60.$(rep b 57).com"
refuse "an s3SecretName of 254 characters is refused (the schema)" "got 254, want 253" s3SecretName="$(rep a 63).$(rep b 63).$(rep c 63).$(rep d 62)"
accept "an s3SecretName of 253 characters is accepted" s3SecretName="$(rep a 63).$(rep b 63).$(rep c 63).$(rep d 61)"
refuse "a bucketPrefix of 55 characters is refused" "bucketPrefix is longer than 54" bucketPrefix="$(rep a 55)"
accept "a bucketPrefix of 54 characters is accepted" bucketPrefix="$(rep a 54)"
refuse "an s3Region of 31 characters is refused" "s3Region is longer than 30" s3Region="$(rep a 31)"
accept "an s3Region of 30 characters is accepted" s3Region="$(rep a 30)"
refuse "a platformNamespace of 64 characters is refused" "platformNamespace is required and must be a valid name" platformNamespace="lasuite-$(rep a 56)"
accept "a platformNamespace of 63 characters is accepted" platformNamespace="lasuite-$(rep a 55)"
refuse "an s3Endpoint longer than 253 characters is refused (the schema)" "got 312, want 253" s3Endpoint="https://$L60.$L60.$L60.$L60.$L60"

echo "== the variables: the S3 endpoint (it is never printed in an error)"
for v in 'ftp://s3.example.com' 'http://s3.example.com' 'https://169.254.169.254/latest' 'https://0xa9fea9fe/latest' \
         'https://s3.example.com/bucket' 'https://s3.example.com/' 'https://s3.example.com:0' 'https://s3.example.com:09' \
         'https://localhost' 'https://minio.lasuite-prod:9000'; do
  refuse "s3Endpoint $v is refused" "s3Endpoint is required and must be a valid name" "s3Endpoint=$v"
done
refuse_quiet "s3Endpoint with a user and a password is refused, the password is not printed" "s3Endpoint is required and must be a valid name" secretpass 's3Endpoint=https://user:secretpass@s3.example.com'
refuse "s3Endpoint with a port above 65535 is refused" "has a port above 65535" 's3Endpoint=https://s3.example.com:99999'
for v in 's3.corp.local' 's3.corp.localhost' 's3.corp.internal' 's3.corp.cluster' 'kubernetes.default.svc' 'a.b.pod' \
         's3.corp.localdomain' 's3.corp.HOME.ARPA' 's3.corp.home.arpa'; do
  refuse "s3Endpoint on the local name $v is refused" "at least three labels" "s3Endpoint=https://$v"
done
accept "s3Endpoint with a port is accepted" 's3Endpoint=https://s3.example.com:8443'
accept "s3Endpoint of a public service is accepted" 's3Endpoint=https://storage.eu-west-3.amazonaws.com'
refuse "s3Region with an underscore is refused" "s3Region is required and must be a valid name" 's3Region=US_East'
refuse "s3Region made of dashes is refused" "s3Region is required and must be a valid name" 's3Region="--"'
refuse "bucketPrefix that is not a bucket name is refused" "bucketPrefix is required and must be a valid name" bucketPrefix=Bad
refuse "bucketPrefix with two dots is refused" "bucketPrefix is required and must be a valid name" 'bucketPrefix="a..b"'
refuse "cnpgSource that is not a catalog name is refused" "cnpgSource is required and must be a valid name" cnpgSource=Bad_X
refuse "cnpgSource that is not one of the two catalogs is refused" "cnpgSource is required and must be a valid name" cnpgSource=redhat-operators
accept "cnpgSource community-operators is accepted" cnpgSource=community-operators
accept "a platformName that is a numeric string is accepted" 'platformName="123"'
accept "a platformNamespace that a lasuite- name of the root may use is accepted" platformNamespace=lasuite-openshift-gitops
accept "argocdNamespace my-gitops is accepted" argocdNamespace=my-gitops
accept "argocdNamespace true (a string) is accepted" 'argocdNamespace="true"'

echo "== the variables: namespaces of the cluster and of the root"
for n in openshift-gitops default kube-system openshift-config cert-manager cert-manager-x cnpg-system argocd lasuite-operator \
         opensearch-operator rhcertmanager-operator default-cloudnativedb openshift-marketplace \
         openshift-cluster-node-tuning-operator olm operators; do
  refuse "platformNamespace $n is refused" "is a namespace of the cluster or of the root" "platformNamespace=$n"
  refuse "suiteNamespace $n is refused" "is a namespace of the cluster or of the root" "suiteNamespace=$n"
done
refuse "suiteNamespace equal to argocdNamespace is refused" "is a namespace of the cluster or of the root" argocdNamespace=lasuite-suite
refuse "argocdNamespace equal to platformNamespace is refused" "is a namespace of the cluster or of the root" argocdNamespace=lasuite-platform
for n in opensearch-operator rhcertmanager-operator openshift-marketplace openshift-config openshift-x openshift cert-manager \
         cert-manager-operator cnpg-system olm operators openshift-operators openshift-gitops-operator kube-system default \
         default-cloudnativedb lasuite-operator; do
  refuse "argocdNamespace $n is refused" "is a namespace of the cluster" "argocdNamespace=$n"
done

# the rendered root of the good variables, of another set of variables, and with argocdNamespace "true": the python checks read them
GOOD_RENDER=$T/root-good.yaml; OTHER_RENDER=$T/root-other.yaml; TRUE_RENDER=$T/root-true.yaml
helm template x "$CHART" --kube-version 1.33.0 -f "$(case_file)" > "$GOOD_RENDER" 2>"$T/err" || bad "the good root does not render: $(head -1 "$T/err")"
helm template x "$CHART" --kube-version 1.33.0 -f "$(case_file platformNamespace=lasuite-other platformName=other suiteNamespace=lasuite-other-suite cnpgSource=community-operators)" > "$OTHER_RENDER" 2>/dev/null || bad "the other root does not render"
helm template x "$CHART" --kube-version 1.33.0 -f "$(case_file 'argocdNamespace="true"')" > "$TRUE_RENDER" 2>/dev/null || bad "the root with argocdNamespace true does not render"

echo "== the rendered root and its children"
python3 -I - "$CHART" "$CHARTS" "$GOOD_RENDER" "$OTHER_RENDER" "$TRUE_RENDER" "$T" <<'PY' > "$T/shape.out"
import os, re, subprocess, sys
import yaml

CHART, CHARTS, GOOD, OTHER, TRUE, T = sys.argv[1:7]
PLAT, SUITE, ARGO, OPNS = 'lasuite-platform', 'lasuite-suite', 'openshift-gitops', 'lasuite-operator'
STABLE = 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable'
INCLUSTER = 'https://kubernetes.default.svc'
SIX = ['rhcertmanager-operator', 'default-cloudnativedb', 'opensearch-operator', 'openshift-cluster-node-tuning-operator',
       'openshift-marketplace', 'lasuite-operator']
WANT_DEST = {'lasuite-certmanager-project': 'rhcertmanager-operator', 'lasuite-certmanager-operator': 'rhcertmanager-operator',
             'lasuite-cloudnativedb-project': 'default-cloudnativedb', 'lasuite-cloudnativedb-operator': 'default-cloudnativedb',
             'lasuite-opensearch-project': 'opensearch-operator', 'lasuite-opensearch-operator': 'opensearch-operator',
             'lasuite-opensearch-app': 'opensearch-operator', 'lasuite-project': OPNS, 'lasuite-operator': OPNS,
             'lasuite-rhbk-project': PLAT, 'lasuite-rhbk-operator': PLAT, 'lasuite-opensearch-bindings-app': PLAT,
             'lasuite-platform-app': PLAT, 'lasuite-suite-project': SUITE, 'lasuite-suite-app': SUITE}
CHARTS5 = ['cluster-certmanager', 'cluster-cloudnativedb', 'cluster-opensearch', 'cluster-rhbk', 'suite']
TENANT, SA, MANAGED = 'lsn-operator-tenant', 'lsn-operator-controller-manager', 'argocd.argoproj.io/managed-by'
SYNC_OPTS = {'CreateNamespace=false', 'FailOnSharedResource=true'}


def check(ok, msg):
    print(('ok   ' if ok else 'FAIL ') + msg)
    return ok


def docs(path):
    return [d for d in yaml.safe_load_all(open(path)) if d]


def apps_of(ds):
    return {d['metadata']['name']: d for d in ds if d['kind'] == 'Application'}


def vo(app):
    """the valuesObject of an Application (the values of its chart, a mapping)"""
    return app['spec']['source']['helm']['valuesObject']


def labels_of(name, ds):
    """the labels that an Application gives to its namespace (additionalLabels is a YAML text in the valuesObject)"""
    raw = ((vo(apps_of(ds)[name]).get('project') or {}).get('project') or {}).get('additionalLabels') or ''
    return yaml.safe_load(raw) or {}


class Strict(yaml.SafeLoader):
    """SafeLoader that refuses a duplicate key (PyYAML keeps the last one)"""


def _no_dup(loader, node, deep=False):
    seen = set()
    for k, _ in node.value:
        key = loader.construct_object(k, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(None, None, 'duplicate key %r' % (key,), k.start_mark)
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep)


Strict.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _no_dup)


def dup_error(text):
    """the first duplicate key of a multi-document text, or ''"""
    for part in re.split(r'(?m)^---\s*$', text):
        try:
            yaml.load(part, Loader=Strict)
        except yaml.YAMLError as e:
            return str(e).splitlines()[0]
    return ''


def has_key(x, key):
    if isinstance(x, dict):
        return key in x or any(has_key(v, key) for v in x.values())
    if isinstance(x, list):
        return any(has_key(v, key) for v in x)
    return False


def walk(x, where, out):
    """the empty or dotted values of the name-like keys"""
    if isinstance(x, dict):
        for k, v in x.items():
            walk(v, where + '/' + str(k), out)
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk(v, where + '/%d' % i, out)
    elif isinstance(x, str) and where.rsplit('/', 1)[-1] in ('hostname', 'namespace', 'domain', 'name', 'endpoint', 'technicalDomain') \
            and (x.strip() == '' or x.startswith('.') or x.endswith('.')):
        out.append('%s=%r' % (where, x))


def leaks(found):
    """(Application, kind, name) of every Secret and of every object with an expose-* annotation"""
    return [(n, o['kind'], (o.get('metadata') or {}).get('name')) for n, o in found
            if o['kind'] == 'Secret' or any(str(k).startswith('template.openshift.io/expose-')
                                            for k in ((o.get('metadata') or {}).get('annotations') or {}))]


def binds_operator(o):
    """a binding that reaches the operator ServiceAccount: as a ServiceAccount, as a User, or through the groups of ServiceAccounts"""
    if o['kind'] not in ('RoleBinding', 'ClusterRoleBinding'):
        return False
    for sub in o.get('subjects') or []:
        name = str(sub.get('name', ''))
        if sub.get('kind') == 'ServiceAccount' and name == SA:
            return True
        if sub.get('kind') == 'User' and re.fullmatch(r'system:serviceaccount:[^:]*:' + re.escape(SA), name):
            return True
        if sub.get('kind') == 'Group' and (name == 'system:serviceaccounts' or name.startswith('system:serviceaccounts:')):
            return True
    return False


def tenant_refs(found):
    """(application, kind, namespace) of every binding whose roleRef is the tenant ClusterRole"""
    return sorted((n, o['kind'], o['metadata'].get('namespace', '')) for n, o in found
                  if o['kind'] in ('RoleBinding', 'ClusterRoleBinding') and (o.get('roleRef') or {}).get('name') == TENANT)


def has_operator_dep(chart):
    meta = yaml.safe_load(open(os.path.join(CHARTS, chart, 'Chart.yaml')))
    return any(d.get('name') == 'operator' and d.get('alias', 'operator') == 'operator' for d in meta.get('dependencies') or [])


def switches(chart):
    v = yaml.safe_load(open(os.path.join(CHARTS, chart, 'values.yaml')))
    return [k for k, x in v.items() if isinstance(x, dict) and isinstance(x.get('enabled'), bool)]


def first_error(text):
    return next((line.strip() for line in text.splitlines() if line.startswith('Error')), text.strip()[:200])[:260]


# ---- the rendered root (the good variables) ----
good_text = open(GOOD).read()
ds = docs(GOOD)
prjs = [d for d in ds if d['kind'] == 'AppProject']
apps = [d for d in ds if d['kind'] == 'Application']
by = apps_of(ds)
prj = prjs[0]['spec'] if prjs else {}
dests = prj.get('destinations') or []
dest_ns = {d['namespace'] for d in dests}
suite_version = yaml.safe_load(open(os.path.join(CHART, 'Chart.yaml')))['version']
other = docs(OTHER)
true_ds = docs(TRUE)


def sp(a):
    return a['spec'].get('syncPolicy') or {}


check(len(prjs) == 1 and prjs[0]['metadata']['name'] == 'lasuite' and len(apps) == 15 and len(ds) == 16,
      'the root renders one AppProject lasuite and 15 Applications, nothing else (%d objects)' % len(ds))
check(sorted(by) == sorted(WANT_DEST), 'the 15 Applications have the names of the root')
check(all(d['metadata'].get('namespace') == ARGO for d in ds), 'every object is in argocdNamespace (openshift-gitops)')
check(all(a['spec']['project'] == 'lasuite' for a in apps), 'every Application is in the AppProject lasuite')
check(not dup_error(good_text) and dup_error('a: 1\na: 2\n'), 'the rendered root has no duplicate key (self-test: a duplicate is seen)')
check(set(prj) == {'clusterResourceWhitelist', 'description', 'destinations', 'roles', 'sourceRepos'},
      'the AppProject has no other field (no namespaceResourceWhitelist, sourceNamespaces, destinationServiceAccounts)')
check(prj.get('sourceRepos') == [STABLE], 'the AppProject has the stable index as its only source repository (literal)')
check(prj.get('roles') == [{'name': 'admin', 'description': 'All privileges to the group system:cluster-admins in the project',
                            'policies': ['p, proj:lasuite:admin, *, *, */*, allow', 'g, system:cluster-admins, role:admin'],
                            'groups': ['system:cluster-admins']}],
      'the AppProject has exactly the role admin, its two policies and the group system:cluster-admins')
check(prj.get('clusterResourceWhitelist') == [{'group': '', 'kind': 'Namespace'},
                                              {'group': 'security.openshift.io', 'kind': 'SecurityContextConstraints'},
                                              {'group': 'rbac.authorization.k8s.io', 'kind': 'ClusterRole'},
                                              {'group': 'rbac.authorization.k8s.io', 'kind': 'ClusterRoleBinding'},
                                              {'group': 'apiextensions.k8s.io', 'kind': 'CustomResourceDefinition'},
                                              {'group': 'admissionregistration.k8s.io', 'kind': 'ValidatingWebhookConfiguration'},
                                              {'group': 'lasuite.startx.fr', 'kind': 'SuitePlatform'}],
      'the AppProject allows exactly the seven cluster kinds of the root')
check(dests == [{'namespace': n, 'server': INCLUSTER} for n in SIX + [PLAT, SUITE]],
      'the AppProject has exactly eight destinations on the cluster of the instance: the six of the chart, then the two namespaces of root.vars')
check(not any('*' in d['namespace'] or '{{' in d['namespace'] for d in dests) and len(dest_ns) == len(dests),
      'the destinations hold no pattern, no template and no duplicate')
check([x['namespace'] for x in [d for d in other if d['kind'] == 'AppProject'][0]['spec']['destinations']]
      == SIX + ['lasuite-other', 'lasuite-other-suite'],
      'in another render the destinations follow root.vars (the six, then the two namespaces)')
check(all(set(a['spec']) <= {'destination', 'info', 'project', 'source', 'syncPolicy', 'ignoreDifferences'}
          and set(a['spec']['source']) <= {'chart', 'repoURL', 'targetRevision', 'helm'}
          and set(a['spec']['source']['helm']) == {'valuesObject'} and isinstance(vo(a), dict) for a in apps),
      'every Application has one source whose helm holds valuesObject only (a mapping), and no spec key besides destination, info, project, source, syncPolicy and ignoreDifferences')
check(all(a['spec']['destination']['server'] == INCLUSTER and a['spec']['destination']['namespace'] in dest_ns for a in apps),
      'every Application deploys to a namespace of the AppProject, on the cluster of the instance')
check(all(by[n]['spec']['destination']['namespace'] == WANT_DEST[n] for n in WANT_DEST if n in by),
      'each Application deploys to the namespace of its chart, and the platform and Suite Applications to the namespaces of root.vars')
check(all(a['spec']['source'].get('repoURL') == STABLE for a in apps), 'every Application reads the stable index of the repository')
check(all(a['spec']['source'].get('chart') in CHARTS5 and re.fullmatch(r'\d+\.\d+\.\d+', str(a['spec']['source'].get('targetRevision')))
          and 'path' not in a['spec']['source'] for a in apps),
      'every Application is a Helm repository source of one of the five charts, at an exact version')
check(all(a['spec']['source']['targetRevision'] == suite_version for a in apps if a['spec']['source']['chart'] == 'suite'),
      'the children that run chart suite take the version of chart suite (%s)' % suite_version)
check(sum(1 for a in apps if a['spec']['source']['chart'] == 'suite') == 5,
      'five children of the root run chart suite (lasuite-project, lasuite-operator, lasuite-platform-app, lasuite-suite-app, lasuite-suite-project)')
check(all(set(sp(a)) <= {'automated', 'syncOptions', 'retry'} and sp(a).get('automated') == {'prune': True, 'selfHeal': True}
          and 'retry' in sp(a) and SYNC_OPTS <= set(sp(a).get('syncOptions') or []) for a in apps),
      'every Application: automated prune and selfHeal, a retry, the sync options CreateNamespace=false and FailOnSharedResource=true, and no other syncPolicy key')
check(all(('resources-finalizer.argocd.argoproj.io' in (a['metadata'].get('finalizers') or [])) == (not a['metadata']['name'].endswith('-project'))
          for a in apps), 'the -project Applications have no finalizer, the others have the resources finalizer')
check(len({str(a['metadata']['annotations']['argocd.argoproj.io/sync-wave']) for a in apps}) == 15, 'every Application has its own sync wave')
check(not [n for n in by if re.search(r'(^|-)(docs|drive|messages|filescanner)(-|$)', n.replace('lasuite-', '', 1))],
      'no Application is named after an app (docs, drive, messages, filescanner)')
rh = vo(by['lasuite-rhbk-operator'])['operator']['subscription']
check(rh['version'] == 'v26.6.10-opr.1' and rh['operator']['channel'] == 'stable-v26.6' and rh['operator']['installPlanApproval'] == 'Automatic',
      'the RHBK subscription is v26.6.10-opr.1 on the channel stable-v26.6, with installPlanApproval Automatic')
sv = vo(by['lasuite-suite-app'])['suite']['spec']
check(sv['domain'] == 'example.com' and sv['platformRef']['name'] == 'platform'
      and sv['components'][0]['external']['credentialsSecretRef']['name'] == 'lasuite-s3'
      and vo(by['lasuite-platform-app'])['suitePlatform']['spec']['namespace'] == PLAT,
      'the Suite takes domain, platformName and s3SecretName of root.vars, and the platform namespace is platformNamespace')


def cnpg(found):
    return apps_of(found)['lasuite-cloudnativedb-operator']['spec']['source']['helm']['valuesObject']['operator']['subscription']['operator']['source']['name']


check(cnpg(ds) == 'certified-operators' and cnpg(other) == 'community-operators',
      'cnpgSource reaches the CloudNativePG subscription (the default certified-operators, and community-operators when set)')
check(apps_of(other)['lasuite-rhbk-project']['spec']['destination']['namespace'] == 'lasuite-other',
      'in another render the Applications follow root.vars (the platform namespace lasuite-other)')

# the three namespaces that the root creates are enrolled: the label managed-by is the argocdNamespace, as a string
for n in ('lasuite-opensearch-project', 'lasuite-rhbk-project', 'lasuite-suite-project'):
    v = labels_of(n, ds).get(MANAGED)
    check(isinstance(v, str) and v == ARGO, 'the namespace of %s carries %s: openshift-gitops, as a string' % (n, MANAGED))
check(labels_of('lasuite-rhbk-project', ds).get('lasuite.startx.fr/platform') == 'platform'
      and 'lasuite.startx.fr/tenant-of' not in labels_of('lasuite-rhbk-project', ds),
      'the platform namespace carries the platform label and never tenant-of')
check(labels_of('lasuite-suite-project', ds).get('lasuite.startx.fr/tenant-of') == 'platform'
      and 'lasuite.startx.fr/platform' not in labels_of('lasuite-suite-project', ds),
      'the Suite namespace carries tenant-of and never the platform label')
v = labels_of('lasuite-rhbk-project', true_ds).get(MANAGED)
check(isinstance(v, str) and v == 'true', 'argocdNamespace "true" reaches the label managed-by as the string "true"')

empty = []
for a in apps:
    walk(a['spec']['destination'], a['metadata']['name'] + '/destination', empty)
    walk(vo(a), a['metadata']['name'], empty)
walk(dests, 'AppProject/destinations', empty)
check(not empty, 'no hostname, namespace, domain, name or endpoint of the root is empty or ends with a dot (%s)' % '; '.join(empty[:3]))

OG = ['lasuite-certmanager-operator', 'lasuite-cloudnativedb-operator', 'lasuite-operator', 'lasuite-rhbk-operator']


def ignores_og(a):
    return any(i.get('kind') == 'OperatorGroup' and '/metadata/annotations/olm.providedAPIs' in (i.get('jsonPointers') or [])
               for i in a['spec'].get('ignoreDifferences') or []) and 'RespectIgnoreDifferences=true' in (sp(a).get('syncOptions') or [])


og = [n for n in by if (vo(by[n]).get('operator') or {}).get('enabled') is True and has_operator_dep(by[n]['spec']['source']['chart'])]
check(sorted(og) == sorted(OG) and all(ignores_og(by[n]) for n in OG),
      'the Applications that render an OperatorGroup ignore olm.providedAPIs and respect it (%s)' % ' '.join(sorted(og)))
missing = []
for a in apps:
    for s in switches(a['spec']['source']['chart']):
        if not isinstance(vo(a).get(s), dict) or not isinstance(vo(a)[s].get('enabled'), bool):
            missing.append('%s:%s' % (a['metadata']['name'], s))
check(not missing, 'every Application sets every switch of its chart explicitly %s' % (' '.join(missing[:3])))
used = set()
for f in ('root-appproject.yaml', 'root-applications.yaml'):
    used |= set(re.findall(r'\$vars\.([A-Za-z0-9_]+)', open(os.path.join(CHART, 'templates', f)).read()))
declared = set(yaml.safe_load(open(os.path.join(CHART, 'values-aoa-lasuite.yaml')))['root']['vars'])
REQUIRED = {'domain', 'platformNamespace', 'suiteNamespace', 'platformName', 's3SecretName', 's3Endpoint', 'argocdNamespace',
            'cnpgSource', 'bucketPrefix', 's3Region'}
check(used <= declared | REQUIRED and not (REQUIRED & declared),
      'every $vars.<name> of the templates is a variable of values-aoa-lasuite.yaml, or one of the six required variables that have no value there')
check('{{' not in good_text, 'no template is left in the rendered root')

# ---- the children: every Application renders its chart from its valuesObject ----
renders = {}
for a in apps:
    n, chart = a['metadata']['name'], a['spec']['source']['chart']
    vf = os.path.join(T, n + '.values.yaml')
    with open(vf, 'w') as f:
        yaml.safe_dump(vo(a), f)
    r = subprocess.run(['helm', 'template', 'x', os.path.join(CHARTS, chart), '--kube-version', '1.33.0', '-f', vf],
                       capture_output=True, text=True)
    good = r.returncode == 0
    if good:
        renders[n] = [d for d in yaml.safe_load_all(r.stdout) if d]
    check(good, '%s renders its chart %s from its valuesObject%s' % (n, chart, '' if good else ' (%s)' % first_error(r.stderr)))
complete = len(renders) == len(apps)
ALL = [(n, o) for n in renders for o in renders[n]]


def scan(cond, msg):
    """the scans need every render: a missing one fails them too (fail closed)"""
    check(complete and cond, msg + ('' if complete else ' (not verified: %d of %d renders failed)' % (len(apps) - len(renders), len(apps))))


for n, ns, label, other_label in (('lasuite-rhbk-project', PLAT, 'lasuite.startx.fr/platform', 'lasuite.startx.fr/tenant-of'),
                                  ('lasuite-suite-project', SUITE, 'lasuite.startx.fr/tenant-of', 'lasuite.startx.fr/platform')):
    ob = renders.get(n, [])
    rbs = [o for o in ob if o['kind'] == 'RoleBinding']
    nss = [o for o in ob if o['kind'] == 'Namespace']
    check(n in renders and len(rbs) == 1 and rbs[0]['metadata']['name'] == TENANT and rbs[0]['metadata'].get('namespace') == ns
          and not {o['kind'] for o in ob} & {'ClusterRoleBinding', 'ClusterRole', 'Role'},
          '%s renders exactly one RoleBinding %s in %s, and no ClusterRole, ClusterRoleBinding or Role' % (n, TENANT, ns))
    if rbs:
        rb = rbs[0]
        check(rb['roleRef'] == {'apiGroup': 'rbac.authorization.k8s.io', 'kind': 'ClusterRole', 'name': TENANT}
              and rb['subjects'] == [{'kind': 'ServiceAccount', 'name': SA, 'namespace': OPNS}]
              and (rb['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false',
              '%s: the RoleBinding binds only the ClusterRole %s to the ServiceAccount %s of %s, with Prune=false' % (n, TENANT, SA, OPNS))
    lab = (nss[0]['metadata'].get('labels') or {}) if len(nss) == 1 else {}
    ann = (nss[0]['metadata'].get('annotations') or {}) if len(nss) == 1 else {}
    check(len(nss) == 1 and nss[0]['metadata']['name'] == ns and lab.get(label) == 'platform' and other_label not in lab
          and lab.get(MANAGED) == ARGO and ann.get('argocd.argoproj.io/sync-options') == 'Prune=false,Delete=false',
          '%s: the namespace %s carries %s=platform and managed-by, never %s, with Prune=false and Delete=false' % (n, ns, label, other_label))
opn = [o for o in renders.get('lasuite-project', []) if o['kind'] == 'Namespace']
check('lasuite-project' in renders and len(opn) == 1 and opn[0]['metadata']['name'] == OPNS
      and (opn[0]['metadata'].get('annotations') or {}).get('argocd.argoproj.io/sync-options') == 'Prune=false,Delete=false',
      'lasuite-project renders the operator namespace %s with Prune=false and Delete=false' % OPNS)

SELF = [('x', {'kind': 'Secret', 'metadata': {'name': 's'}}),
        ('y', {'kind': 'ServiceAccount', 'metadata': {'name': 'sa', 'annotations': {'template.openshift.io/expose-password': '{.data.x}'}}})]
check(len(leaks(SELF)) == 2, 'the scan sees a Secret and an expose-* annotation (self-test)')
scan(not leaks(ALL), 'no child of the root renders a Secret or an expose-* annotation')
check(not any(has_key(vo(a), 'dockercfg') for a in apps), 'no Application sets a dockercfg key, at any depth')
scan(not [(n, o['kind']) for n, o in ALL if (o.get('metadata') or {}).get('namespace') == ARGO],
     'no object of any child is created in openshift-gitops')
WANT_REFS = [('lasuite-rhbk-project', 'RoleBinding', PLAT), ('lasuite-suite-project', 'RoleBinding', SUITE)]
scan(tenant_refs(ALL) == WANT_REFS, 'no other RoleBinding or ClusterRoleBinding refers to the ClusterRole %s, whatever its name and subjects' % TENANT)
named = sorted((n, o['kind'], o['metadata'].get('namespace', '')) for n, o in ALL if (o.get('metadata') or {}).get('name') == TENANT)
scan(named == WANT_REFS, 'nothing else than the two RoleBindings is named %s' % TENANT)
SUBS = [{'kind': 'ServiceAccount', 'name': SA, 'namespace': 'x'}, {'kind': 'User', 'name': 'system:serviceaccount:x:' + SA},
        {'kind': 'Group', 'name': 'system:serviceaccounts'}, {'kind': 'Group', 'name': 'system:serviceaccounts:lasuite-prod'}]
check(all(binds_operator({'kind': 'RoleBinding', 'metadata': {'name': 'x'}, 'subjects': [s]}) for s in SUBS),
      'the scan of the operator ServiceAccount sees it as a ServiceAccount, a User and through the two groups (self-test)')
scan(not [(n, o['metadata'].get('name')) for n, o in ALL if binds_operator(o) and o['metadata'].get('name') != TENANT],
     'no other binding of any child has the ServiceAccount %s as a subject' % SA)
PY
rc=$?
[[ $rc -eq 0 ]] || bad "the rendered checks stopped with an error (rc=$rc, see the traceback above)"
cat "$T/shape.out"
PASS=$((PASS + $(grep -c '^ok ' "$T/shape.out"))); FAIL=$((FAIL + $(grep -c '^FAIL ' "$T/shape.out")))
echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
