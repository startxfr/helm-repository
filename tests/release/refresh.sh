#!/usr/bin/env bash
# Tests (no network, stub helm) of the dependency refresh of a release (DL3, cache first): releaseAllCharts runs no `helm repo update` at its start,
# each chart resolves with `helm dependency update --skip-refresh` (packageDependencies), and only a missing cache refreshes the repositories,
# once for the chart, not counted. Usage: tests/release/refresh.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
mkdir -p "$W/bin" "$W/charts/demo" "$W/tmp"
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\n' > "$W/charts/demo/Chart.yaml"
# the stub helm: "dependency update" fails with the real cache-miss text when FAIL_SKIP is set and the call is --skip-refresh; everything else succeeds
cat > "$W/bin/helm" <<'S'
#!/usr/bin/env bash
echo "helm $*" >> "$HELM_LOG"
if [[ "$1 $2" == "dependency update" ]]; then
    n=$(( $(cat "$HELM_COUNT" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$HELM_COUNT"
    if [[ "$*" == *--skip-refresh* && -n "${FAIL_SKIP:-}" ]]; then
        echo "Error: no cached repository for demo found. (try 'helm repo update'): open /cache/repository/demo-index.yaml: no such file or directory" >&2
        exit 1
    fi
fi
exit 0
S
chmod +x "$W/bin/helm"

# the functions under test, extracted from the cli (as the retry tests do), and releaseAllCharts (its run is replaced by the harness)
extract() { awk -v f="$1" '$0 ~ "^function "f" \\{" {p=1} p {print} p && /^}/ {exit}' "$ROOT/.tools/cli"; }
{ for f in releaseNow releaseLogInit releaseLogStep releaseTimed releaseLogSummary packageDependencySnapshot packageDependencyRestore packageDependencyKind packageDependencyUndeclared packageDependencyUnavailable packageDependencyAttempt packageDependencyVerify packageDependencies routerChartPackage releaseAllCharts; do extract "$f"; done; } > "$W/funcs.sh"
cat > "$W/harness.sh" <<'S'
source "$ROOT/.tools/config"
export PATH="$W/bin:$PATH" HELM_LOG="$W/helm.log" HELM_COUNT="$W/count" PROJECT_CHARTPATH="$W/charts" PROJECT_PATH="$W/repo" PROJECT_LIBPATH="$ROOT/.tools" TMPDIR="$W/tmp"
SXHELM_SIGN=disabled
git() { :; }
chartReadVersion() { echo 21.3.1; }
sleep() { :; }
source "$W/funcs.sh"
# the run of the charts is replaced by one chart, so that releaseAllCharts (its start and its bookkeeping) is what is tested
releaseAllChartsRun() { echo "run" >> "$HELM_LOG"; routerChartPackage demo; }
# the verification of the vendored set needs a committed index: not in this harness (the verification is tested in dependency-retry.sh)
packageDependencyVerify() { return 0; }
S

# run COMMAND...: a fresh run in the harness; RC, the helm calls in $W/helm.log, the output in $W/out
run() {
    rm -rf "$W/count" "$W/tmp"; mkdir -p "$W/tmp"; : > "$W/helm.log"
    ( export ROOT W; source "$W/harness.sh"; "$@" ) > "$W/out" 2>&1
    RC=$?
}
modes() { grep '^helm dependency update' "$W/helm.log" | awk '{ print ($0 ~ /--skip-refresh/) ? "skip" : "refresh" }' | tr '\n' ' '; }

# 1. a single chart resolves cache first: one call with --skip-refresh, no repo update
run routerChartPackage demo
if [[ $RC -eq 0 && "$(modes)" == "skip " ]] && ! grep -q '^helm repo update' "$W/helm.log"; then
    ok "a single chart: one dependency update with --skip-refresh, and no helm repo update"
else
    bad "single chart: rc=$RC modes=[$(modes)] log=$(cat "$W/helm.log")"
fi

# 2. a run of several charts does not start with a helm repo update
run releaseAllCharts x y
if [[ $RC -eq 0 ]] && ! grep -q '^helm repo update' "$W/helm.log" && grep -q '^run$' "$W/helm.log"; then
    ok "a run of charts makes no helm repo update at its start (the charts resolve from the cache)"
else
    bad "run start: rc=$RC log=$(cat "$W/helm.log")"
fi

# 3. the chart of a run is cache first too: --skip-refresh, one call
if [[ "$(modes)" == "skip " ]]; then
    ok "the chart of the run starts with --skip-refresh"
else
    bad "the chart of the run: modes=[$(modes)] log=$(cat "$W/helm.log")"
fi

# 4. a cache that misses in a run: one refresh of the chart (not counted), packaged, the run continues with rc 0
FAIL_SKIP=1 run releaseAllCharts x y
if [[ $RC -eq 0 && "$(modes)" == "skip refresh " ]] && grep -q 'refreshed once\|the repositories are refreshed' "$W/out"; then
    ok "a missing cache in a run: one refresh of the chart, not counted, the run continues"
else
    bad "missing cache in a run: rc=$RC modes=[$(modes)] out=$(cat "$W/out")"
fi

# 5. the flag of the former design is gone from the cli (the first attempt is always cache first)
if grep -q 'PACKAGE_SKIP_REFRESH' "$ROOT/.tools/cli"; then
    bad "PACKAGE_SKIP_REFRESH is still in .tools/cli"
else
    ok "PACKAGE_SKIP_REFRESH is gone from .tools/cli"
fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
