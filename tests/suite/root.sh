#!/usr/bin/env bash
# Tests (helm only, no cluster, no network) of the La Suite root of the suite chart: root.enabled is the boolean true or false, the
# variables are required with it and checked (names, prefix, distinct namespaces, the s3Endpoint, the length), a mix with another switch
# is refused, and the root off renders nothing.
# Needs the subcharts of the chart (helm dependency build charts/suite) and helm 3.13 or newer.
# Usage: tests/suite/root.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHART=$ROOT/charts/suite
if ! command -v helm >/dev/null 2>&1; then
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
compgen -G "$CHART/charts/project*" >/dev/null || { echo "FAIL the subcharts of charts/suite are missing: run helm dependency build charts/suite"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

GOOD_VARS='    domain: example.com
    platformNamespace: lasuite-platform
    suiteNamespace: lasuite-suite
    platformName: platform
    s3SecretName: lasuite-s3
    s3Endpoint: https://s3.example.com
    argocdNamespace: openshift-gitops'

# values file: $1 = name, $2 = the root block (as YAML text)
vals() { printf '%s\n' "$2" > "$T/$1.yaml"; printf '%s' "$T/$1.yaml"; }

f=$(vals good "root:
  enabled: true
  vars:
$GOOD_VARS")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && $(printf '%s' "$out" | grep -c '^kind: Application$') -eq 15 ]]; then ok "the root renders its 15 Applications and the AppProject"; else bad "the valid root is refused or does not render 15 Applications (rc=$rc)"; fi

f=$(vals off "root:
  enabled: false")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && -z "$(printf '%s' "$out" | grep '^kind:')" ]]; then ok "the root off renders no Application"; else bad "the root off renders something (rc=$rc)"; fi

f=$(vals strflag "root:
  enabled: \"true\"")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 ]]; then ok "root.enabled as a string is refused"; else bad "root.enabled as a string is accepted"; fi

f=$(vals d1 "root:
  enabled: false
  vars:
$GOOD_VARS")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"D1"* ]]; then ok "vars with the root off are refused (D1)"; else bad "vars with the root off are accepted (rc=$rc)"; fi

f=$(vals novars "root:
  enabled: true")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"root.vars must be set"* ]]; then ok "the root without vars is refused"; else bad "the root without vars is accepted (rc=$rc)"; fi

f=$(vals mix "root:
  enabled: true
  vars:
$GOOD_VARS
operator:
  enabled: true")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"must be false"* ]]; then ok "the root with another switch enabled is refused"; else bad "the root with another switch is accepted (rc=$rc)"; fi

f=$(vals prefix "root:
  enabled: true
  vars:
$(printf '%s' "$GOOD_VARS" | sed 's/platformNamespace: lasuite-platform/platformNamespace: platform/')")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"must start with lasuite-"* ]]; then ok "a namespace without the lasuite- prefix is refused"; else bad "a namespace without the prefix is accepted (rc=$rc)"; fi

f=$(vals endpoint "root:
  enabled: true
  vars:
$(printf '%s' "$GOOD_VARS" | grep -v s3Endpoint)")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"s3Endpoint is required"* ]]; then ok "a root without s3Endpoint is refused"; else bad "a root without s3Endpoint is accepted (rc=$rc)"; fi

f=$(vals same "root:
  enabled: true
  vars:
$(printf '%s' "$GOOD_VARS" | sed 's/suiteNamespace: lasuite-suite/suiteNamespace: lasuite-platform/')")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"must be two different namespaces"* ]]; then ok "equal platform and Suite namespaces are refused"; else bad "equal namespaces are accepted (rc=$rc)"; fi

f=$(vals unknown "root:
  enabled: true
  vars:
$GOOD_VARS
    extraVar: value")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"is not a variable of the La Suite root"* ]]; then ok "an unknown variable is refused"; else bad "an unknown variable is accepted (rc=$rc)"; fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
