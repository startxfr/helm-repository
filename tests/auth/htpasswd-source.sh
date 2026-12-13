#!/usr/bin/env bash
# Tests (helm only, no cluster, no network) of the htpasswd sources of cluster-auth: an htpasswd backend needs one source (existingSecret,
# htpasswdContent or externalSecret.enabled), an existingSecret is read from openshift-config only, and it combines with no inline content.
# Usage: tests/auth/htpasswd-source.sh   (needs helm 3.13 or newer; cluster-auth has no subchart)
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHART=$ROOT/charts/cluster-auth
if ! command -v helm >/dev/null 2>&1; then
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

# values: $1 = name, $2 = the lines of the backend (after "    - ")
values() {
  printf 'auth:\n  enabled: true\n  authBackend:\n    - %s\n' "$2" > "$T/$1.yaml"
  printf '%s' "$T/$1.yaml"
}

f=$(values existing "name: t1-htpasswd
      type: htpasswd
      existingSecret: true")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *'name: "t1-htpasswd-htpasswd-auth"'* && -z "$(printf '%s\n' "$out" | grep '^  name: "t1-htpasswd-htpasswd-auth"')" ]]; then
  ok "existingSecret renders the reference and no Secret"; else bad "existingSecret (rc=$rc)"; fi

f=$(values inline "name: t1-htpasswd
      type: htpasswd
      htpasswdContent: |
        t:!")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"kind: Secret"* ]]; then ok "htpasswdContent still renders its Secret"; else bad "htpasswdContent (rc=$rc)"; fi

f=$(values nosource "name: t1-htpasswd
      type: htpasswd")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"has no source"* ]]; then ok "a backend with no source is refused"; else bad "a backend with no source is accepted (rc=$rc)"; fi

f="$T/tenant.yaml"
printf 'auth:\n  enabled: true\n  namespace: tenant-x\n  authBackend:\n    - name: t1-htpasswd\n      type: htpasswd\n      existingSecret: true\n' > "$f"
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"read from openshift-config only"* ]]; then ok "existingSecret outside openshift-config is refused"; else bad "existingSecret outside openshift-config is accepted (rc=$rc)"; fi

f=$(values both "name: t1-htpasswd
      type: htpasswd
      existingSecret: true
      htpasswdContent: |
        t:!")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"sets existingSecret and htpasswdContent"* ]]; then ok "existingSecret with inline content is refused"; else bad "existingSecret with inline content is accepted (rc=$rc)"; fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
