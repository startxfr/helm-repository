#!/usr/bin/env bash
# CI checks of the helm-repository charts. Plain bash + helm + python3, no other dependency, so it runs the same way on
# a laptop, in GitHub Actions (.github/workflows/ci.yml) and later in GitLab CI.
#
# Usage:
#   .github/scripts/ci-check.sh static                   JSON schemas, docs/charts copies, misspellings, internal pins < chart version,
#                                                        no http:// repository in the dependencies of a chart
#                                                        every GitHub Action of .github/workflows pinned by a full commit SHA, its tag in a comment
#   .github/scripts/ci-check.sh charts ["pattern ..."]   helm lint + helm template of the matching charts (default: all)
#   .github/scripts/ci-check.sh argocd                   render and lint the values-app files and check the ArgoCD examples
#   .github/scripts/ci-check.sh schema                   values.yaml keys missing from values.schema.json (blocking;
#                                                        fails by default; CI_SCHEMA_STRICT=false = report only)
#   .github/scripts/ci-check.sh toggles [chart ...]      every <key>.enabled switched on alone must render
#   .github/scripts/ci-check.sh conventions [chart ...]  README section order, titles, duplicates, Values files coverage
#                                                        (report only by default; CI_CONVENTIONS_STRICT=true = fail on a finding,
#                                                        set in the `conventions` job of ci.yml and in .gitlab/ci-checks.yml)
#   .github/scripts/ci-check.sh all                      static + charts + argocd
#   .github/scripts/ci-check.sh chart-one <chart>        one chart (used by the parallel run)
#
# Patterns are shell globs on the chart names, for example: "cluster-[a-f]*" or "chaos* example-*".
# Environment:
#   CI_JOBS        number of charts checked in parallel (default 4)
#   CI_BASE_REF    git ref the misspelling guard compares with (default origin/devel, falls back to HEAD~1)
#   CI_SPELLING    all (default: the whole tree, failing) | changed (only the lines added since CI_BASE_REF) | off
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT" || exit 2
CI_JOBS=${CI_JOBS:-4}
CI_SPELLING=${CI_SPELLING:-all}

# Misspellings that CLAUDE.md asks to fix on sight (ERE, case insensitive)
SPELLING='theses resources|environement|plateform|ressource|functionnal|organisational|recommandations|others values availables|other available values|projet'
SPELLING_GRAPHANA='graphana'
# the two scripts that test the old cluster-dvo keys (the matrix of inputs names them on purpose) are allowed too, exactly these two files
SPELLING_GRAPHANA_EXCLUDES=(':!charts/cluster-dvo' ':!docs/charts/cluster-dvo.md' ':!.tools/quality/dvo-matrix.py' ':!.tools/quality/dvo-matrix2.py')
# Not checked: CLAUDE.md, the conventions page and checker and the three .tools/quality scripts that rename or look for the old title
# 'Other available values' (they quote the misspellings) and the roadmap/ADR pages, the generated indexes, the French
# web templates, the French console links of cluster-console (plateforme, ressources...) and the cluster-dvo values
# keys named graphana (kept for compatibility, never rename them)
# "graphana" alone is allowed in the cluster-dvo chart and in its documentation copy, in the full and in the added-lines mode; the other
# misspellings and every other path stay refused
SPELLING_EXCLUDES=(':!CLAUDE.md' ':!webtpl' ':!**/webtpl/**' ':!docs/repos' ':!docs/roadmap' ':!docs/adr' ':!*.tgz' ':!*.prov' ':!*.asc' ':!.github/scripts/ci-check.sh' ':!.github/scripts/readme-conventions.py' ':!docs/contribute-conventions.md' ':!.tools/quality/order-title-fix.py' ':!.tools/quality/readme-layout-check.py' ':!.tools/quality/values-files-reorg.py' ':!charts/cluster-console/values-m*.yaml')

log() { printf '%s\n' "$*"; }

check_schemas() {
    local f bad=0
    for f in charts/*/values.schema.json; do
        python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" 2>/dev/null || { log "FAIL schema is not valid JSON: $f"; bad=1; }
    done
    [[ $bad -eq 0 ]] && log "ok   every values.schema.json is valid JSON"
    return $bad
}

check_docs() {
    local c bad=0
    for c in $(ls charts); do
        [[ -f charts/$c/README.md ]] || continue
        if [[ ! -f docs/charts/$c.md ]]; then log "FAIL docs/charts/$c.md is missing"; bad=1
        elif ! cmp -s "charts/$c/README.md" "docs/charts/$c.md"; then log "FAIL docs/charts/$c.md differs from charts/$c/README.md"; bad=1; fi
    done
    [[ $bad -eq 0 ]] && log "ok   docs/charts/<chart>.md equal charts/<chart>/README.md"
    return $bad
}

# Offline: an internal dependency pin (a chart served by this repository bucket) is an exact version strictly lower than the version
# of the chart that carries it (ADR-0006). That a pin is published is only proved online (bump-pins.py --check, release-preflight.sh).
check_pins() {
    local out
    if out=$(python3 -I .tools/bump-pins.py --check-offline 2>&1); then log "ok   internal pins are lower than their chart version"; return 0; fi
    log "FAIL internal pins (ADR-0006):"; head -40 <<<"$out"; return 1
}

# spelling_hits_all: every offending line of the tree ("graphana" is allowed in cluster-dvo only)
spelling_hits_all() {
    git grep -nIiE -- "$SPELLING" -- . "${SPELLING_EXCLUDES[@]}" || true
    git grep -nIiE -- "$SPELLING_GRAPHANA" -- . "${SPELLING_EXCLUDES[@]}" "${SPELLING_GRAPHANA_EXCLUDES[@]}" || true
}

# spelling_hits_added <base>: offending lines among the lines added since <base> ("graphana" is allowed in cluster-dvo only, as in the full mode)
spelling_hits_added() {
    git diff -U0 "$1" -- . "${SPELLING_EXCLUDES[@]}" | grep -E '^\+[^+]' | grep -iE -- "$SPELLING" || true
    git diff -U0 "$1" -- . "${SPELLING_EXCLUDES[@]}" "${SPELLING_GRAPHANA_EXCLUDES[@]}" | grep -E '^\+[^+]' | grep -iE -- "$SPELLING_GRAPHANA" || true
}

check_spelling() {
    case "$CI_SPELLING" in
        off) log "skip misspelling guard (CI_SPELLING=off)"; return 0 ;;
        all)
            local hits
            hits=$(spelling_hits_all)
            if [[ -n "$hits" ]]; then log "FAIL misspellings in the tree ($(wc -l <<<"$hits") lines, see CLAUDE.md):"; head -60 <<<"$hits"; return 1; fi
            log "ok   no misspelling in the tree"; return 0 ;;
    esac
    local base=${CI_BASE_REF:-origin/devel}
    git rev-parse --verify -q "$base" >/dev/null || base=HEAD~1
    git rev-parse --verify -q "$base" >/dev/null || { log "skip misspelling guard (no base ref)"; return 0; }
    local added
    added=$(spelling_hits_added "$base")
    if [[ -n "$added" ]]; then
        log "FAIL misspellings in the lines added since $base (see CLAUDE.md):"; head -40 <<<"$added"; return 1
    fi
    log "ok   no misspelling in the lines added since $base"
}

# Offline: no dependency of a chart is fetched over plain http:// (charts/*/Chart.yaml dependencies[], .github/scripts/dependency-repos.py)
check_dependency_repos() {
    local out
    if out=$(python3 -I .github/scripts/dependency-repos.py charts 2>&1); then log "ok   no http:// repository in the dependencies of the charts"; return 0; fi
    log "FAIL dependencies of the charts fetched over plain http:"; head -40 <<<"$out"; return 1
}

# Offline: every action of the workflows is pinned by a full commit SHA (40 lowercase hex) with its tag in a trailing comment:
#   uses: owner/repo[/path]@<sha> # vX.Y.Z. A uses: line of another form (a tag, a branch, a local or docker action) is a failure, and no uses: line at all is a failure.
check_actions_pinned() {
    local f line n=0 bad=0
    for f in .github/workflows/*.yml .github/workflows/*.yaml; do
        [[ -f "$f" ]] || continue
        while IFS= read -r line; do
            n=$((n + 1))
            if [[ ! "$line" =~ ^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]+[A-Za-z0-9._/-]+@[0-9a-f]{40}[[:space:]]+#[[:space:]]v[0-9]+\.[0-9]+\.[0-9]+[[:space:]]*$ ]]; then
                log "FAIL $f: an action is not pinned by a full commit SHA with its tag in a comment: $line"
                bad=1
            fi
        done < <(grep -E '^[[:space:]]*(-[[:space:]]+)?uses:' "$f")
    done
    [[ $n -gt 0 ]] || { log "FAIL no uses: line in .github/workflows (nothing to check)"; return 1; }
    [[ $bad -eq 0 ]] || return 1
    log "ok   $n uses: line(s) of .github/workflows pinned by a full commit SHA, tag in a comment"
}

static() {
    local rc=0
    check_schemas || rc=1
    check_docs || rc=1
    check_spelling || rc=1
    check_pins || rc=1
    check_dependency_repos || rc=1
    check_actions_pinned || rc=1
    return $rc
}

# helm lint and helm template of one chart, in a throw-away copy so the working tree stays untouched
chart_one() {
    local c=$1 tmp rc=0 out f
    [[ -f charts/$c/Chart.yaml ]] || { echo "unknown chart: $c"; return 2; }
    tmp=$(mktemp -d)
    out=$(mktemp)
    {
        cp -r "charts/$c" "$tmp/$c"
        rm -rf "$tmp/$c/charts" "$tmp/$c/Chart.lock"
        if grep -q '^dependencies:' "$tmp/$c/Chart.yaml"; then
            if ! { helm dependency update "$tmp/$c" >"$tmp/dep.log" 2>&1 || { sleep 3; helm dependency update "$tmp/$c" >"$tmp/dep.log" 2>&1; }; }; then
                echo "SKIP $c: dependencies not resolvable ($(tail -1 "$tmp/dep.log"))"
                echo "SKIPPED" >"$tmp/status"
            fi
        fi
        if [[ ! -f $tmp/status ]]; then
            if helm lint "$tmp/$c" >"$tmp/lint.log" 2>&1; then echo "ok   $c: helm lint"; else echo "FAIL $c: helm lint"; sed 's/^/       /' "$tmp/lint.log" | head -15; rc=1; fi
            for f in "" "$tmp/$c"/values-startx*.yaml; do
                [[ -n $f && ! -f $f ]] && continue
                local label=${f##*/}; label=${label:-default values}
                if helm template ci "$tmp/$c" ${f:+-f "$f"} >"$tmp/t.log" 2>&1; then echo "ok   $c: helm template ($label)"
                else echo "FAIL $c: helm template ($label)"; sed 's/^/       /' "$tmp/t.log" | head -8; rc=1; fi
            done
        fi
    } >"$out" 2>&1
    cat "$out"
    rm -rf "$tmp" "$out"
    return $rc
}

charts() {
    local pats=("$@") c list=()
    [[ ${#pats[@]} -eq 0 ]] && pats=('*')
    set -f
    local words=() p
    for p in "${pats[@]}"; do read -ra w <<<"$p"; words+=("${w[@]}"); done
    set +f
    for c in $(ls charts); do
        [[ -f charts/$c/Chart.yaml ]] || continue
        for p in "${words[@]}"; do
            # shellcheck disable=SC2053
            if [[ $c == $p ]]; then list+=("$c"); break; fi
        done
    done
    [[ ${#list[@]} -eq 0 ]] && { log "no chart matches: ${words[*]}"; return 1; }
    log "checking ${#list[@]} chart(s) with $CI_JOBS job(s): ${list[*]}"
    printf '%s\n' "${list[@]}" | xargs -P "$CI_JOBS" -I{} "${BASH_SOURCE[0]}" chart-one {} | tee /tmp/ci-charts.$$.log
    local fails skips
    fails=$(grep -c '^FAIL' /tmp/ci-charts.$$.log) skips=$(grep -c '^SKIP' /tmp/ci-charts.$$.log)
    rm -f /tmp/ci-charts.$$.log
    log "summary: ${#list[@]} chart(s), $fails failure(s), $skips skipped"
    [[ $fails -eq 0 ]]
}


# argocd: every charts/cluster-argocd/values-app-*.yaml is rendered with the cluster-argocd chart and every rendered
# Application must have a spec.source.repoURL, a spec.destination.namespace and a revision that is not the implicit
# default (master) unless the values file asks for it; every charts/*/examples/argocd/*.yaml must parse and an
# Application that reads a Helm chart must use the range 21.3.x (pin an exact version in production, ADR-0004)
# and be well formed (Application: spec, project, destination, source; AppProject: sourceRepos, destinations; Kustomization: existing resources)
check_argocd() {
    local tmp f name rc=0 app repo rev dest n explicit
    tmp=$(mktemp -d)
    cp -r charts/cluster-argocd "$tmp/cluster-argocd"
    rm -rf "$tmp/cluster-argocd/charts" "$tmp/cluster-argocd/Chart.lock"
    if ! { helm dependency update "$tmp/cluster-argocd" >"$tmp/dep.log" 2>&1 || { sleep 3; helm dependency update "$tmp/cluster-argocd" >"$tmp/dep.log" 2>&1; }; }; then
        log "FAIL argocd: the dependencies of cluster-argocd cannot be resolved ($(tail -1 "$tmp/dep.log"))"; rm -rf "$tmp"; return 1
    fi
    for f in charts/cluster-argocd/values-app-*.yaml; do
        name=${f##*/}
        if ! helm template argocd-ci "$tmp/cluster-argocd" -f "$f" >"$tmp/out.yaml" 2>"$tmp/err.log"; then
            log "FAIL $name: helm template failed: $(grep -m1 '^Error' "$tmp/err.log" | cut -c1-300 || true)"; rc=1; continue
        fi
        # helm lint is stricter than helm template (a duplicate document separator is refused by lint only)
        if ! helm lint "$tmp/cluster-argocd" -f "$f" >"$tmp/lint.log" 2>&1; then
            log "FAIL $name: helm lint failed: $(grep -m1 'ERROR' "$tmp/lint.log")"; rc=1
        fi
        yq e '.application.list[] | .name + "\t" + ((.source.rev // .source.targetRevision // "") | tostring)' "$f" >"$tmp/explicit.tsv" 2>/dev/null
        yq e 'select(.kind == "Application") | .metadata.name + "\t" + (.spec.source.repoURL // "") + "\t" + (.spec.source.targetRevision // "") + "\t" + (.spec.destination.namespace // "")' "$tmp/out.yaml" >"$tmp/apps.tsv" 2>/dev/null
        n=0
        while IFS=$'\t' read -r app repo rev dest; do
            [[ -z $app || $app == '---' ]] && continue
            n=$((n + 1))
            [[ -n $repo ]] || { log "FAIL $name: Application $app has no spec.source.repoURL"; rc=1; }
            [[ -n $dest ]] || { log "FAIL $name: Application $app has no spec.destination.namespace"; rc=1; }
            if [[ -z $rev ]]; then log "FAIL $name: Application $app has no spec.source.targetRevision"; rc=1
            elif [[ $rev == master ]]; then
                explicit=$(awk -F'\t' -v a="$app" '$1 == a {print $2; exit}' "$tmp/explicit.tsv")
                [[ $explicit == master ]] || { log "FAIL $name: Application $app uses the implicit revision master (set source.rev)"; rc=1; }
            fi
        done <"$tmp/apps.tsv"
        [[ $n -gt 0 ]] || { log "FAIL $name: no Application is rendered"; rc=1; }
    done
    # the root of La Suite numerique is rendered by chart suite (root.enabled true), from its own values file: it must lint and render its
    # 15 Applications and the AppProject, with no "Fail:" line (helm lint reports a refusal as an INFO line and exits 0). s3Endpoint has no
    # default: a test value is given. The tombstone of cluster-argocd must fail, and a root with another switch enabled must fail.
    root_vars=(--set-string root.vars.s3Endpoint=https://s3.example.test --set-string root.vars.domain=example.invalid --set-string root.vars.platformNamespace=lasuite-platform --set-string root.vars.suiteNamespace=lasuite-suite --set-string root.vars.platformName=platform --set-string root.vars.s3SecretName=lasuite-s3 --set-string root.vars.argocdNamespace=openshift-gitops --set-string root.vars.cnpgSource=certified-operators --set-string root.vars.s3Region=us-east-1 --set-string root.vars.bucketPrefix=lasuite)
    rm -rf "$tmp/suite"; cp -r charts/suite "$tmp/suite"; rm -rf "$tmp/suite/charts" "$tmp/suite/Chart.lock"
    if ! { helm dependency update "$tmp/suite" >"$tmp/dep.log" 2>&1 || { sleep 3; helm dependency update "$tmp/suite" >"$tmp/dep.log" 2>&1; }; }; then
        log "FAIL suite: the dependencies of chart suite cannot be resolved ($(tail -1 "$tmp/dep.log"))"; rc=1
    else
        if ! helm lint "$tmp/suite" -f charts/suite/values-aoa-lasuite.yaml "${root_vars[@]}" >"$tmp/lint.log" 2>&1; then
            log "FAIL suite/values-aoa-lasuite.yaml: helm lint failed: $(grep -m1 'ERROR' "$tmp/lint.log")"; rc=1
        elif grep -q 'Fail:' "$tmp/lint.log"; then
            log "FAIL suite/values-aoa-lasuite.yaml: helm lint ran the guard of the root and it refused (exit code 0, INFO line): $(grep -m1 'Fail:' "$tmp/lint.log" | cut -c1-300)"; rc=1
        fi
        if ! helm template lasuite-ci "$tmp/suite" --kube-version 1.34.0 -f charts/suite/values-aoa-lasuite.yaml "${root_vars[@]}" >"$tmp/root.yaml" 2>"$tmp/err.log"; then
            log "FAIL suite/values-aoa-lasuite.yaml: helm template failed: $(grep -m1 '^Error' "$tmp/err.log" | cut -c1-300 || true)"; rc=1
        elif [[ $(grep -c '^kind: Application$' "$tmp/root.yaml") -ne 15 ]]; then
            log "FAIL suite/values-aoa-lasuite.yaml: the root does not render its 15 Applications"; rc=1
        fi
        # the negative cases must fail for the expected reason, not for any error (a missing dependency would pass them otherwise)
        if out=$(helm template argocd-ci "$tmp/cluster-argocd" --kube-version 1.34.0 -f charts/cluster-argocd/values-aoa-lasuite.yaml 2>&1); then
            log "FAIL cluster-argocd/values-aoa-lasuite.yaml: the tombstone renders (it must fail)"; rc=1
        elif ! grep -q 'moved to the suite chart' <<<"$out"; then
            log "FAIL cluster-argocd/values-aoa-lasuite.yaml: the tombstone fails for another reason: $(grep -m1 'Error' <<<"$out" | cut -c1-300)"; rc=1
        fi
        # a generic templated Application with a variable that is not a La Suite name still renders (application.vars is a feature of the chart)
        printf 'application:\n  enabled: true\n  vars:\n    greeting: hello\n  list:\n    - name: generic\n      templated: true\n      source:\n        chart: cluster-redis\n        rev: 21.3.1\n' > "$tmp/generic.yaml"
        if ! helm template argocd-ci "$tmp/cluster-argocd" --kube-version 1.34.0 -f "$tmp/generic.yaml" >/dev/null 2>"$tmp/generic.err"; then
            log "FAIL cluster-argocd: a generic templated Application with application.vars does not render: $(grep -m1 'Error' "$tmp/generic.err" | cut -c1-300)"; rc=1
        fi
        # application.vars holding domain alone (a generic name, not a La Suite trigger) renders
        printf 'application:\n  vars:\n    domain: example.invalid\n' > "$tmp/domain.yaml"
        if ! helm template argocd-ci "$tmp/cluster-argocd" --kube-version 1.34.0 -f "$tmp/domain.yaml" >/dev/null 2>"$tmp/domain.err"; then
            log "FAIL cluster-argocd: application.vars holding domain alone does not render (a generic name): $(grep -m1 'Error' "$tmp/domain.err" | cut -c1-300)"; rc=1
        fi
        # the old shape of the La Suite root is refused whatever the value of lasuiteMoved, and whatever the file it comes with (no argocd_pins needed)
        for probe in 'lasuiteMoved: false' 'argocd_project:\n  list:\n    - name: lasuite' 'application:\n  list:\n    - name: lasuite-x\n      source:\n        chart: cluster-redis\n        rev: 21.3.1' 'application:\n  vars:\n    platformNamespace: lasuite-platform' 'application:\n  vars:\n    s3Endpoint: https://s3.example.invalid'; do
            printf "$probe\n" > "$tmp/probe.yaml"
            if out=$(helm template argocd-ci "$tmp/cluster-argocd" --kube-version 1.34.0 -f "$tmp/probe.yaml" 2>&1); then
                log "FAIL cluster-argocd: the old La Suite shape renders (it must fail): $probe"; rc=1
            elif ! grep -q 'moved to the suite chart' <<<"$out"; then
                log "FAIL cluster-argocd: the old La Suite shape fails for another reason: $probe: $(grep -m1 'Error' <<<"$out" | cut -c1-300)"; rc=1
            fi
        done
        if out=$(helm template lasuite-ci "$tmp/suite" -f charts/suite/values-aoa-lasuite.yaml --kube-version 1.34.0 "${root_vars[@]}" --set operator.enabled=true 2>&1); then
            log "FAIL suite: a root with another switch enabled renders (it must fail)"; rc=1
        elif ! grep -q 'must be false' <<<"$out"; then
            log "FAIL suite: a root with another switch fails for another reason: $(grep -m1 'Error' <<<"$out" | cut -c1-300)"; rc=1
        fi
    fi
    for f in charts/*/examples/argocd/*.yaml; do
        if ! yq e '.' "$f" >/dev/null 2>"$tmp/err.log"; then log "FAIL $f does not parse: $(head -1 "$tmp/err.log")"; rc=1; continue; fi
        while IFS= read -r rev; do
            [[ -z $rev || $rev == '---' ]] && continue
            [[ $rev == '21.3.x' ]] || { log "FAIL $f: targetRevision '$rev' of a Helm chart source must be the range 21.3.x"; rc=1; }
        done < <(yq e 'select(.kind == "Application" and ((.spec.source.chart // "") != "")) | .spec.source.targetRevision' "$f" 2>/dev/null)
    done
    # every values file named in a valueFiles list (examples and values-app files) must exist in the chart the Application reads
    python3 -I - >"$tmp/valuefiles.log" <<'PY' || rc=1
import glob, os, sys
import yaml
bad = 0
def check(origin, source, helm):
    global bad
    chart = (source or {}).get('chart') or os.path.basename((source or {}).get('path') or '')
    if isinstance(helm, str):
        helm = yaml.safe_load(helm)
    for vf in (helm or {}).get('valueFiles') or []:
        if chart and os.path.isdir('charts/' + chart) and not os.path.isfile('charts/%s/%s' % (chart, vf)):
            print('FAIL %s: valueFiles %s does not exist in charts/%s' % (origin, vf, chart)); bad = 1
for f in sorted(glob.glob('charts/*/examples/argocd/*.yaml')):
    for d in yaml.safe_load_all(open(f)):
        if isinstance(d, dict) and d.get('kind') == 'Application':
            check(f, d.get('spec', {}).get('source'), (d.get('spec', {}).get('source') or {}).get('helm'))
for f in sorted(glob.glob('charts/cluster-argocd/values-app-*.yaml')):
    for app in (yaml.safe_load(open(f)) or {}).get('application', {}).get('list') or []:
        check(f + ' ' + str(app.get('name')), app.get('source'), app.get('helm'))
sys.exit(bad)
PY
    [[ -s "$tmp/valuefiles.log" ]] && cat "$tmp/valuefiles.log"
    # every ArgoCD example must be a well formed Application, AppProject or Kustomization: the keys the Argo CD CRDs require and nothing
    # misplaced (a lost line break once glued a finalizer to the spec: the Application had no spec and the examples still parsed)
    python3 -I - >"$tmp/structure.log" <<'PY' || rc=1
import glob, os, re, sys
import yaml
bad = 0
def fail(origin, msg):
    global bad
    print('FAIL %s: %s' % (origin, msg)); bad = 1
def has(d, *keys):
    return isinstance(d, dict) and all(d.get(k) not in (None, '', [], {}) for k in keys)
def target(origin, what, d):
    if not isinstance(d, dict):
        fail(origin, '%s must be a mapping' % what); return
    if not (d.get('server') or d.get('name')):
        fail(origin, '%s needs a server or a name' % what)
    if not d.get('namespace'):
        fail(origin, '%s needs a namespace' % what)
    for k in d:
        if k not in ('server', 'name', 'namespace'):
            fail(origin, 'unknown key %s in %s' % (k, what))
def source(origin, s):
    if not isinstance(s, dict):
        fail(origin, 'a source must be a mapping'); return
    for k in ('repoURL', 'targetRevision'):
        if not s.get(k):
            fail(origin, 'source.%s is missing' % k)
    if not (s.get('chart') or s.get('path') or s.get('ref')):
        fail(origin, 'source needs a chart (Helm repository), a path (git) or a ref (multi-source values)')
    for k in s:
        if k not in ('repoURL', 'targetRevision', 'chart', 'path', 'helm', 'kustomize', 'directory', 'plugin', 'ref', 'name'):
            fail(origin, 'unknown key %s in source' % k)
    h = s.get('helm')
    if h is not None and not isinstance(h, dict):
        fail(origin, 'source.helm must be a mapping'); return
    if isinstance(h, dict):
        vf = h.get('valueFiles')
        if vf is not None and not (isinstance(vf, list) and all(isinstance(x, str) for x in vf)):
            fail(origin, 'helm.valueFiles must be a list of file names')
        if isinstance(h.get('values'), str):
            try:
                if not isinstance(yaml.safe_load(h['values']) or {}, dict):
                    fail(origin, 'helm.values must hold a mapping')
            except yaml.YAMLError as e:
                fail(origin, 'helm.values does not parse: %s' % str(e).splitlines()[0])
def application(origin, d):
    m, spec = d['metadata'], d.get('spec')
    if not m.get('namespace'):
        fail(origin, 'metadata.namespace is missing')
    for k in m:
        if k not in ('name', 'generateName', 'namespace', 'labels', 'annotations', 'finalizers'):
            fail(origin, 'unknown key %s in metadata' % k)
    fin = m.get('finalizers')
    if fin is not None and not (isinstance(fin, list) and all(isinstance(x, str) and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._/-]*', x) for x in fin)):
        fail(origin, 'metadata.finalizers must be a list of finalizer names (got %r)' % (fin,))
    if not isinstance(spec, dict):
        fail(origin, 'spec is missing'); return
    for k in spec:
        if k not in ('project', 'source', 'sources', 'destination', 'syncPolicy', 'ignoreDifferences', 'info', 'revisionHistoryLimit'):
            fail(origin, 'unknown key %s in spec' % k)
    if not has(spec, 'project'):
        fail(origin, 'spec.project is missing')
    if 'destination' not in spec:
        fail(origin, 'spec.destination is missing')
    else:
        target(origin, 'spec.destination', spec['destination'])
    if ('source' in spec) == ('sources' in spec):
        fail(origin, 'spec needs exactly one of source and sources')
    for s in ([spec['source']] if 'source' in spec else spec.get('sources') or []):
        source(origin, s)
    sp = spec.get('syncPolicy')
    if sp is not None:
        if not isinstance(sp, dict):
            fail(origin, 'spec.syncPolicy must be a mapping')
        else:
            for k in sp:
                if k not in ('automated', 'syncOptions', 'retry', 'managedNamespaceMetadata'):
                    fail(origin, 'unknown key %s in spec.syncPolicy' % k)
            so = sp.get('syncOptions')
            if so is not None and not (isinstance(so, list) and all(isinstance(x, str) and '=' in x for x in so)):
                fail(origin, 'spec.syncPolicy.syncOptions must be a list of Option=value strings')
    ig = spec.get('ignoreDifferences')
    if ig is not None and not (isinstance(ig, list) and all(isinstance(x, dict) and x.get('kind') for x in ig)):
        fail(origin, 'spec.ignoreDifferences must be a list of mappings with a kind')
def appproject(origin, d):
    spec = d.get('spec')
    if not d['metadata'].get('namespace'):
        fail(origin, 'metadata.namespace is missing')
    if not isinstance(spec, dict):
        fail(origin, 'spec is missing'); return
    if not (isinstance(spec.get('sourceRepos'), list) and spec['sourceRepos']):
        fail(origin, 'spec.sourceRepos must be a non empty list')
    dests = spec.get('destinations')
    if not (isinstance(dests, list) and dests):
        fail(origin, 'spec.destinations must be a non empty list')
    for x in dests or []:
        target(origin, 'a destination', x)
    for k in ('clusterResourceWhitelist', 'namespaceResourceWhitelist'):
        for x in spec.get(k) or []:
            if not (isinstance(x, dict) and 'group' in x and x.get('kind')):
                fail(origin, '%s entries need a group and a kind' % k)
for f in sorted(glob.glob('charts/*/examples/argocd/*.yaml')):
    raw = open(f, 'rb').read()
    if not raw.endswith(b'\n'):
        fail(f, 'the file must end with a line break')
    try:
        docs = [x for x in yaml.safe_load_all(raw) if x is not None]
    except yaml.YAMLError as e:
        fail(f, 'does not parse: %s' % str(e).splitlines()[0]); continue
    if not docs:
        fail(f, 'is empty')
    for d in docs:
        if not (isinstance(d, dict) and d.get('apiVersion') and d.get('kind')):
            fail(f, 'every document needs an apiVersion and a kind'); continue
        if d['kind'] in ('Application', 'AppProject') and not (has(d.get('metadata'), 'name') or (d['kind'] == 'Application' and has(d.get('metadata'), 'generateName'))):
            fail(f, '%s needs metadata.name (or metadata.generateName for an Application)' % d['kind']); continue
        if d['kind'] == 'Application':
            if d['apiVersion'] != 'argoproj.io/v1alpha1':
                fail(f, 'Application apiVersion must be argoproj.io/v1alpha1')
            application(f, d)
        elif d['kind'] == 'AppProject':
            if d['apiVersion'] != 'argoproj.io/v1alpha1':
                fail(f, 'AppProject apiVersion must be argoproj.io/v1alpha1')
            appproject(f, d)
        elif d['kind'] == 'Kustomization':
            res, comp = d.get('resources'), d.get('components')
            for key, val in (('resources', res), ('components', comp)):
                if val is not None and not (isinstance(val, list) and all(isinstance(x, str) for x in val)):
                    fail(f, 'Kustomization %s must be a list of paths' % key)
            res = res if isinstance(res, list) and all(isinstance(x, str) for x in res) else []
            comp = comp if isinstance(comp, list) and all(isinstance(x, str) for x in comp) else []
            if not (res or comp):
                fail(f, 'Kustomization needs a resources or a components list')
            for r in res + comp:
                # a remote base (URL, go-getter git::https://..., git@...) cannot be checked offline; a local entry is a file or a directory next to the Kustomization
                if re.match(r'^([a-z][a-z0-9+.-]*(://|::)|git@|github\.com/)', str(r)):
                    continue
                if not os.path.exists(os.path.join(os.path.dirname(f), str(r))):
                    fail(f, 'Kustomization entry %s does not exist' % r)
sys.exit(bad)
PY
    [[ -s "$tmp/structure.log" ]] && cat "$tmp/structure.log"
    rm -rf "$tmp"
    [[ $rc -eq 0 ]] && log "ok   argocd: $(ls charts/cluster-argocd/values-app-*.yaml | wc -l) values-app files render, $(ls charts/*/examples/argocd/*.yaml | wc -l) examples are valid, every valueFiles exists"
    return $rc
}

case "${1:-all}" in
    static)    static ;;
    charts)    shift; charts "$@" ;;
    chart-one) shift; chart_one "$@" ;;
    argocd)    check_argocd ;;
    toggles)   shift; python3 .tools/render-golden.py toggles "$@" ;;
    schema)    python3 .github/scripts/schema-drift.py $([[ ${CI_SCHEMA_STRICT:-true} == true ]] && echo --strict) ;;
    conventions) shift; python3 .github/scripts/readme-conventions.py "$@" ;;
    all)       rc=0; static || rc=1; charts || rc=1; check_argocd || rc=1; exit $rc ;;
    *)         sed -n '2,19p' "${BASH_SOURCE[0]}"; exit 2 ;;
esac
