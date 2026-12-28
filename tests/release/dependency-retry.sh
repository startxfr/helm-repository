#!/usr/bin/env bash
# Tests (stub helm, no network) of the retry of helm dependency update in a release: packageDependencies of .tools/cli, called by
# routerChartPackage, with the real values of .tools/config (PACKAGE_DEPENDENCY_RETRIES, PACKAGE_DEPENDENCY_PAUSES). The pauses are logged by a
# stub of sleep, not slept. The error texts are real helm 3.19 and 3.21 messages (index download wrapped in "cannot be reached: <cause>", tgz
# download, cache miss) or the texts of the Go HTTP client. Covered: a retry after a transport error only (the allowlist, and 502, 503, 504), a
# refusal for any other HTTP status and for a parse or a certificate error, a cache miss refreshed, a stale cache refused (or refreshed on the
# first attempt of a multi-chart run), charts/, tmpcharts/ and Chart.lock restored before each retry, the same end state after the last
# failure as before the run, the multi-chart path (--skip-refresh first, one refresh, then the retries).
# A package that helm reports as resolved is verified against the committed index (DL1b): a mismatch packages nothing and is not retried.
# Usage: tests/release/dependency-retry.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
mkdir -p "$W/bin" "$W/tmp"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
# the good package of dep 1.0.0 (deterministic bytes), and a repository whose COMMITTED index (docs/repos/21/index.yaml) records its digest
source "$ROOT/.tools/config"
mkdir -p "$W/good/src/dep"
printf 'apiVersion: v2\nname: dep\nversion: 1.0.0\n' > "$W/good/src/dep/Chart.yaml"
tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner -cf - -C "$W/good/src" dep | gzip -n > "$W/good/dep-1.0.0.tgz"
export GOOD_TGZ="$W/good/dep-1.0.0.tgz"
mkdir -p "$W/repo/docs/repos/21"
printf 'apiVersion: v1\nentries:\n  dep:\n  - name: dep\n    version: 1.0.0\n    digest: %s\n' "$(sha256sum "$GOOD_TGZ" | cut -d' ' -f1)" > "$W/repo/docs/repos/21/index.yaml"
git -C "$W/repo" init -q
git -C "$W/repo" add docs
git -C "$W/repo" commit -q -m "index"

# Stub helm. "dependency update": the n-th call takes the n-th outcome of FAKE_DEP_PLAN (comma separated; "ok" once the plan is spent).
# A failing outcome leaves a truncated .tgz and a partial tmpcharts/ behind, as an interrupted download does. "package" logs what the
# package would hold in charts/ at that moment. An outcome sets either msg (the text after the usual prefix) or full (the whole stderr).
cat > "$W/bin/helm" <<'S'
#!/usr/bin/env bash
echo "helm $*" >> "$HELM_LOG"
case "$1 $2" in
"dependency update")
    n=$(( $(cat "$HELM_COUNT" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$HELM_COUNT"
    dir=${*: -1}
    IFS=, read -r -a plan <<<"${FAKE_DEP_PLAN:-}"
    outcome=${plan[$((n - 1))]:-ok}
    echo "state $n $(cd "$dir" && find . -mindepth 1 | sort | tr '\n' ' ')" >> "$HELM_LOG"
    msg=""; full=""
    case "$outcome" in
    ok)
        rm -rf "$dir/charts"; mkdir -p "$dir/charts"
        cp "$GOOD_TGZ" "$dir/charts/dep-1.0.0.tgz"
        printf 'lock' > "$dir/Chart.lock"
        echo "Saving 1 charts"
        exit 0 ;;
    tampered-ok)
        # helm reports success, but the package is not the one the committed index records (DL1b): the same name and version, other bytes
        rm -rf "$dir/charts"; mkdir -p "$dir/charts"
        src=$(mktemp -d); mkdir -p "$src/dep"
        printf 'apiVersion: v2\nname: dep\nversion: 1.0.0\n' > "$src/dep/Chart.yaml"
        printf 'changed\n' > "$src/dep/NOTES.txt"
        tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner -cf - -C "$src" dep | gzip -n > "$dir/charts/dep-1.0.0.tgz"
        rm -rf "$src"
        echo "Saving 1 charts"
        exit 0 ;;
    # transport errors (retried)
    transport-reset)    msg="read: connection reset by peer" ;;
    transport-refused)  msg="dial tcp: connection refused" ;;
    transport-io)       msg="i/o timeout" ;;
    transport-client)   msg='Get "https://repo.example.invalid/dep-1.0.0.tgz": net/http: request canceled (Client.Timeout exceeded while awaiting headers)' ;;
    transport-eof)      msg="unexpected EOF" ;;
    transport-tls)      msg="TLS handshake timeout" ;;
    transport-deadline) msg="context deadline exceeded" ;;
    transport-tempdns)  msg="dial tcp: lookup repo.example.invalid: temporary failure in name resolution" ;;
    gw-502)             msg="502 Bad Gateway" ;;
    gw-503)             msg="503 Service Unavailable" ;;
    gw-504)             msg="504 Gateway Timeout" ;;
    idx-reset)  full='Error: could not find : chart dep not found in http://repo.example.invalid: looks like "http://repo.example.invalid" is not a valid chart repository or cannot be reached: Get "http://repo.example.invalid/index.yaml": read tcp 127.0.0.1:40000->127.0.0.1:8443: read: connection reset by peer' ;;
    idx-eof)    full='Error: could not find : chart dep not found in http://repo.example.invalid: looks like "http://repo.example.invalid" is not a valid chart repository or cannot be reached: unexpected EOF' ;;
    tgz-reset)  full='Error: could not download http://repo.example.invalid/project-21.3.501.tgz: Get "http://repo.example.invalid/project-21.3.501.tgz": read tcp 127.0.0.1:40001->127.0.0.1:8443: read: connection reset by peer' ;;
    tgz-eof)    full='Error: could not download http://repo.example.invalid/project-21.3.501.tgz: unexpected EOF' ;;
    # refusals (never retried)
    stop-403)           msg="403 Forbidden" ;;
    stop-404)           msg="404 Not Found" ;;
    stop-408)           msg="408 Request Timeout" ;;
    stop-500)           msg="500 Internal Server Error" ;;
    stop-version)       msg="no chart version found for dep-9.9.9" ;;
    stop-digest)        msg="sha256 digest mismatch for dep-1.0.0.tgz" ;;
    stop-cert)          msg="x509: certificate signed by unknown authority" ;;
    stop-yaml)          msg="error converting YAML to JSON" ;;
    stop-dns)           msg="no such host" ;;
    stop-reset-403)     msg="read: connection reset by peer; 403 Forbidden" ;;
    stop-timed)         msg="request timed out" ;;
    other-empty)        msg="" ;;
    idx-403)    full='Error: could not find : chart dep not found in http://repo.example.invalid: looks like "http://repo.example.invalid" is not a valid chart repository or cannot be reached: failed to fetch http://repo.example.invalid/index.yaml : 403 Forbidden' ;;
    idx-x509)   full='Error: could not find : chart dep not found in http://repo.example.invalid: looks like "http://repo.example.invalid" is not a valid chart repository or cannot be reached: x509: certificate signed by unknown authority' ;;
    idx-badyaml) full='Error: could not find : chart dep not found in http://repo.example.invalid: looks like "http://repo.example.invalid" is not a valid chart repository or cannot be reached: error converting YAML to JSON: yaml: line 3: did not find expected key' ;;
    tgz-403)    full='Error: could not download URL: failed to fetch URL : 403 Forbidden' ;;
    tgz-404)    full='Error: could not download URL: failed to fetch URL : 404 Not Found' ;;
    # a cache miss (refreshed) and a stale cache (refused, or refreshed on the first attempt of a multi-chart run)
    cache)      full="Error: no cached repository for dep found. (try 'helm repo update'): open /cache/repository/dep-index.yaml: no such file or directory" ;;
    stale)      full="Error: can't get a valid version for dep 1.0.0 in the cache: the index has no such version" ;;
    *)          msg="unknown outcome $outcome" ;;
    esac
    mkdir -p "$dir/charts" "$dir/tmpcharts"
    printf 'trunc' > "$dir/charts/dep-1.0.0.tgz"
    : > "$dir/tmpcharts/partial"
    if [[ -n "$full" ]]; then
        echo "$full" >&2
    else
        echo "Error: failed to fetch https://repo.example.invalid/dep-1.0.0.tgz : $msg" >&2
    fi
    exit 1 ;;
"package "*)
    if cmp -s "$2/charts/dep-1.0.0.tgz" "$GOOD_TGZ"; then echo "package sees good" >> "$HELM_LOG"; else echo "package sees bad" >> "$HELM_LOG"; fi
    exit 0 ;;
esac
exit 0
S
chmod +x "$W/bin/helm"

# the functions under test, extracted from the cli (as refresh.sh does)
extract() { awk -v f="$1" '$0 ~ "^function "f" \\{" {p=1} p {print} p && /^}/ {exit}' "$ROOT/.tools/cli"; }
{ for f in releaseNow releaseLogInit releaseLogStep releaseTimed releaseLogSummary packageDependencySnapshot packageDependencyRestore packageDependencyKind packageDependencyAttempt packageDependencyVerify packageDependencies routerChartPackage; do extract "$f"; done; } > "$W/funcs.sh"
cat > "$W/harness.sh" <<'S'
source "$ROOT/.tools/config"
export PATH="$W/bin:$PATH" HELM_LOG="$W/helm.log" HELM_COUNT="$W/count" PROJECT_CHARTPATH="$W/charts" PROJECT_PATH="$W/repo" PROJECT_LIBPATH="$ROOT/.tools" TMPDIR="$W/tmp"
[[ -n "${TEST_RETRIES:-}" ]] && PACKAGE_DEPENDENCY_RETRIES=$TEST_RETRIES
SXHELM_SIGN=disabled
git() { :; }
chartReadVersion() { echo 21.3.1; }
sleep() { echo "sleep $1" >> "$HELM_LOG"; }
source "$W/funcs.sh"
S

# state of the chart directory: every path and the content of every file
fingerprint() {
    ( cd "$W/charts/demo" && find . -mindepth 1 | sort | while read -r p; do
        if [[ -f "$p" ]]; then printf '%s %s\n' "$p" "$(cat "$p")"; else printf '%s/\n' "$p"; fi
    done )
}

# run PLAN COMMAND...: a fresh chart with a previous state (a dependency, a lock, a partial tmpcharts/), then the command in the harness.
# Sets RC; the output is in $W/out, the helm calls and the pauses in $W/helm.log. PRESTATE_SYMLINK=yes makes charts/ a symbolic link.
run() {
    local plan=$1; shift
    rm -rf "$W/charts" "$W/tmp" "$W/count"; mkdir -p "$W/charts/demo/charts" "$W/charts/demo/tmpcharts" "$W/tmp"
    printf 'old' > "$W/charts/demo/charts/dep-0.9.0.tgz"
    printf 'previous lock' > "$W/charts/demo/Chart.lock"
    : > "$W/charts/demo/tmpcharts/old"
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n' "$HELM_REPO_BASEURL" > "$W/charts/demo/Chart.yaml"
    if [[ -n "${PRESTATE_SYMLINK:-}" ]]; then
        rm -rf "$W/charts/demo/charts"; mkdir -p "$W/elsewhere"; ln -s "$W/elsewhere" "$W/charts/demo/charts"
    fi
    fingerprint > "$W/pre.fp"
    : > "$W/helm.log"
    ( export FAKE_DEP_PLAN="$plan"; source "$W/harness.sh"; "$@" ) > "$W/out" 2>&1
    RC=$?
}
count()    { grep -c '^helm dependency update' "$W/helm.log"; }
packaged() { grep -q '^helm package' "$W/helm.log"; }
sleeps()   { grep '^sleep ' "$W/helm.log" | tr '\n' ' '; }
state()    { grep "^state $1 " "$W/helm.log" | cut -d' ' -f3-; }
same_end() { fingerprint | cmp -s - "$W/pre.fp"; }
# the kind of each call: skip (--skip-refresh) or refresh
modes()    { grep '^helm dependency update' "$W/helm.log" | awk '{ print ($0 ~ /--skip-refresh/) ? "skip" : "refresh" }' | tr '\n' ' '; }

# 1. the config: two retries, paused 5 s then 15 s
if grep -qx 'PACKAGE_DEPENDENCY_RETRIES=2' "$ROOT/.tools/config" && grep -qx 'PACKAGE_DEPENDENCY_PAUSES="5 15"' "$ROOT/.tools/config"; then
    ok "the config holds two retries, paused 5 s then 15 s"
else
    bad "the config does not hold PACKAGE_DEPENDENCY_RETRIES=2 and PACKAGE_DEPENDENCY_PAUSES=\"5 15\""
fi

# 1b. helm succeeds with the package that the committed index records: verified (DL1b), packaged
run "ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 1 ]] && packaged && grep -q 'package sees good' "$W/helm.log" && grep -q 'matches the committed index' "$W/out"; then
    ok "helm succeeds with the package the committed index records: verified, packaged"
else
    bad "verified success: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

# 2. a transport error is retried, each pattern (the real index and tgz messages included): the second attempt, with --skip-refresh after 5 s,
#    packages the good file; the truncated file of the first attempt is never packaged
for t in transport-reset transport-refused transport-io transport-client transport-eof transport-tls transport-deadline transport-tempdns \
         gw-502 gw-503 gw-504 idx-reset idx-eof tgz-reset tgz-eof; do
    run "$t,ok" routerChartPackage demo
    if [[ $RC -eq 0 && $(count) -eq 2 ]] && packaged && [[ "$(sleeps)" == "sleep 5 " ]] && [[ "$(modes)" == "refresh skip " ]] && grep -q 'package sees good' "$W/helm.log" && ! grep -q 'package sees bad' "$W/helm.log"; then
        ok "$t: retried once after 5 s with --skip-refresh, then packaged the good file"
    else
        bad "$t: rc=$RC calls=$(count) modes=[$(modes)] sleeps=[$(sleeps)] $(grep 'package sees' "$W/helm.log")"
    fi
done

# 3. before the retry the chart is in the state of the first attempt (the truncated .tgz and the partial tmpcharts/ are gone)
run "transport-reset,ok" routerChartPackage demo
if [[ -n "$(state 1)" && "$(state 1)" == "$(state 2)" ]]; then
    ok "the second attempt starts from the state of the first one: charts/, tmpcharts/ and Chart.lock restored"
else
    bad "state before attempt 2 differs from attempt 1: [$(state 1)] [$(state 2)]"
fi
grep -q 'attempt 2' "$W/out" && grep -q 'retry 1 of 2 in 5 s' "$W/out" && ok "the log shows each attempt and the retry with its pause" || bad "the log does not show attempt 2 and the retry: $(cat "$W/out")"

# 4. two retries, then the third attempt passes: 3 calls, pauses 5 then 15, packaged
run "transport-reset,transport-client,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 3 && "$(sleeps)" == "sleep 5 sleep 15 " ]] && packaged && grep -q 'package sees good' "$W/helm.log"; then
    ok "two transport errors, then a pass: 3 calls, paused 5 s then 15 s, packaged"
else
    bad "two retries: rc=$RC calls=$(count) sleeps=[$(sleeps)]"
fi

# 5. three failures: nothing packaged, the existing message, and the same end state as before the run
run "transport-reset,transport-reset,transport-reset" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 3 && "$(sleeps)" == "sleep 5 sleep 15 " ]] && ! packaged && grep -q 'cannot be resolved, nothing packaged' "$W/out" && same_end; then
    ok "fails 3 times: 3 calls, nothing packaged, the same message, and the chart is in the state it was before the run"
else
    bad "fails 3 times: rc=$RC calls=$(count) sleeps=[$(sleeps)] packaged=$(packaged && echo yes || echo no) same_end=$(same_end && echo yes || echo no) out=$(cat "$W/out")"
fi
[[ -z "$(ls -A "$W/tmp")" ]] && ok "the snapshot of the dependency state is removed after the run (nothing left in TMPDIR)" || bad "a file is left in TMPDIR: $(ls -A "$W/tmp")"

# 6. a refusal is never retried: one call, no pause, nothing packaged, the state of the run is restored. This includes the real index 403, the
#    certificate and the parse error after the "cannot be reached" marker, and the tgz 403 and 404
for s in stop-403 stop-404 stop-408 stop-500 stop-version stop-digest stop-cert stop-yaml stop-dns stop-reset-403 stop-timed other-empty \
         idx-403 idx-x509 idx-badyaml tgz-403 tgz-404 stale; do
    run "$s,ok" routerChartPackage demo
    if [[ $RC -ne 0 && $(count) -eq 1 && -z "$(sleeps)" ]] && ! packaged && same_end && ! grep -q 'attempt 2' "$W/out"; then
        ok "$s: not retried (one call, no pause), nothing packaged, the state is restored"
    else
        bad "$s: rc=$RC calls=$(count) sleeps=[$(sleeps)] packaged=$(packaged && echo yes || echo no) out=$(cat "$W/out")"
    fi
done

# 6b. helm reports success with a package that the committed index does not record (DL1b): not packaged, not retried, the state restored
run "tampered-ok" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 1 && -z "$(sleeps)" ]] && ! packaged && same_end && grep -q 'differs from the digest' "$W/out" && grep -q 'not the pinned ones' "$W/out"; then
    ok "helm succeeds with a package the committed index does not record: nothing packaged, no retry, the state restored"
else
    bad "verified mismatch: rc=$RC calls=$(count) sleeps=[$(sleeps)] packaged=$(packaged && echo yes || echo no) out=$(cat "$W/out")"
fi

# 7. a cache miss (real helm message) is refreshed, not refused and not retried with --skip-refresh: one refresh after 5 s, packaged
run "cache,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 2 && "$(sleeps)" == "sleep 5 " && "$(modes)" == "refresh refresh " ]] && packaged && grep -q 'package sees good' "$W/helm.log"; then
    ok "a cache miss ('no cached repository ... no such file or directory') is retried with a refresh, after 5 s, and packaged"
else
    bad "cache miss: rc=$RC calls=$(count) modes=[$(modes)] sleeps=[$(sleeps)] out=$(cat "$W/out")"
fi

# 8. a symbolic link where the dependencies go is refused before any attempt
PRESTATE_SYMLINK=yes run "ok" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 0 ]] && ! packaged && grep -q 'is a symbolic link: refused' "$W/out"; then
    ok "a symbolic link in charts/ is refused before the first attempt"
else
    bad "symbolic link: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

# 9. the retry settings must match: an unusable count stops before any attempt
TEST_RETRIES=3 run "ok" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 0 ]] && grep -q 'do not match' "$W/out"; then
    ok "a retry count with fewer pauses than retries stops before the first attempt"
else
    bad "retry count without pauses: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

# 10. multi-chart run (PACKAGE_SKIP_REFRESH=true): --skip-refresh first, then one refresh, then the retries of --skip-refresh
PACKAGE_SKIP_REFRESH=true run "transport-reset,transport-reset,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 3 && "$(modes)" == "skip refresh skip " && "$(sleeps)" == "sleep 5 " ]] && packaged && grep -q 'package sees good' "$W/helm.log" && grep -q 'retrying with a refresh' "$W/out"; then
    ok "multi-chart: skip-refresh, one refresh, then a retry with --skip-refresh after 5 s, packaged"
else
    bad "multi-chart retry: rc=$RC modes=[$(modes)] sleeps=[$(sleeps)] out=$(cat "$W/out")"
fi

PACKAGE_SKIP_REFRESH=true run "transport-reset,transport-reset,transport-reset,transport-reset" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 4 && "$(sleeps)" == "sleep 5 sleep 15 " ]] && ! packaged && same_end; then
    ok "multi-chart, four failures: 4 calls, paused 5 s then 15 s, nothing packaged, the state restored"
else
    bad "multi-chart, four failures: rc=$RC calls=$(count) sleeps=[$(sleeps)]"
fi

PACKAGE_SKIP_REFRESH=true run "stop-403,ok" routerChartPackage demo
if [[ $RC -ne 0 && $(count) -eq 1 ]] && ! packaged && same_end; then
    ok "multi-chart, 403 on --skip-refresh: no refresh and no retry, nothing packaged"
else
    bad "multi-chart 403: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

PACKAGE_SKIP_REFRESH=true run "cache,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 2 && -z "$(sleeps)" ]] && packaged && grep -q 'retrying with a refresh' "$W/out"; then
    ok "multi-chart, a repository missing from the cache: one refresh, no pause, packaged (as before)"
else
    bad "multi-chart cache miss: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

PACKAGE_SKIP_REFRESH=true run "stale,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 2 && -z "$(sleeps)" ]] && packaged && grep -q 'retrying with a refresh' "$W/out"; then
    ok "multi-chart, a stale cache (the version is not in it): one refresh, no pause, packaged (as before)"
else
    bad "multi-chart stale cache: rc=$RC calls=$(count) out=$(cat "$W/out")"
fi

PACKAGE_SKIP_REFRESH=true run "idx-reset,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 2 && -z "$(sleeps)" ]] && packaged && [[ "$(modes)" == "skip refresh " ]]; then
    ok "multi-chart, a reset of the index on --skip-refresh: one refresh, no pause, packaged"
else
    bad "multi-chart index reset: rc=$RC modes=[$(modes)] sleeps=[$(sleeps)] out=$(cat "$W/out")"
fi

PACKAGE_SKIP_REFRESH=true run "cache,cache,ok" routerChartPackage demo
if [[ $RC -eq 0 && $(count) -eq 3 && "$(sleeps)" == "sleep 5 " && "$(modes)" == "skip refresh refresh " ]] && packaged; then
    ok "multi-chart, two cache misses: one refresh for free, then a refresh after 5 s, packaged"
else
    bad "multi-chart two cache misses: rc=$RC calls=$(count) modes=[$(modes)] sleeps=[$(sleeps)]"
fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
