#!/usr/bin/env bash
# Tests (helm only, no cluster, no network) of the database and Redis credentials of cluster-quay: a Secret rendered from
# quay.db.creds or quay.redis.creds needs a password of its own. The chart has no default: an unset or an empty password fails the
# render, by the schema (values.schema.json) and by the template (required), and the message names the key, never the value.
# Needs the subcharts of the chart (helm dependency build charts/cluster-quay) and helm 3.13 or newer (--skip-schema-validation).
# Usage: tests/quay/creds.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHART=$ROOT/charts/cluster-quay
if ! command -v helm >/dev/null 2>&1; then
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
compgen -G "$CHART/charts/project*" >/dev/null || { echo "FAIL the subcharts of charts/cluster-quay are missing: run helm dependency build charts/cluster-quay"; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }
# the public defaults of the chart before this change: none of them may ever be rendered again
PUBLIC_DEFAULTS=$(printf '%s\n' "secretdemerde" "S3cr3tDeQuay" | while IFS= read -r s; do printf '%s' "$s" | sha256sum | cut -c1-64; done)
TEST_VALUE="test-only-not-a-password"

# values file: $1 = name, $2 = block (db or redis), $3 = password line ("" for none, or 'password: ""', or 'password: value')
values() {
  local f="$T/$1.yaml"
  if [[ "$2" == db ]]; then
    printf 'quay:\n  db:\n    creds:\n      username: user\n      %s\n' "$3" > "$f"
  else
    printf 'quay:\n  redis:\n    enabled: true\n    creds:\n      username: user\n      %s\n' "$3" > "$f"
  fi
  printf '%s' "$f"
}

# 1. a password of its own renders both Secrets, and no public default
f=$(values db-ok db "password: $TEST_VALUE")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"kind: Secret"* && "$out" != *"$(echo "$PUBLIC_DEFAULTS" | head -1)"* ]]; then ok "db: a password of its own renders the Secret"; else bad "db: the valid password was refused or a public default is rendered (rc=$rc)"; fi
f=$(values redis-ok redis "password: $TEST_VALUE")
out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
if [[ $rc -eq 0 && "$out" == *"kind: Secret"* && "$out" != *"$(echo "$PUBLIC_DEFAULTS" | head -1)"* ]]; then ok "redis: a password of its own renders the Secret"; else bad "redis: the valid password was refused or a public default is rendered (rc=$rc)"; fi

# 2. missing and empty passwords fail, through the schema (the default path of helm)
for case in "db|password missing|" "db|password empty|password: \"\"" "redis|password missing|" "redis|password empty|password: \"\""; do
  block=${case%%|*}; rest=${case#*|}; label=${rest%%|*}; line=${rest#*|}
  name="$block-$(echo "$label" | tr ' ' '-')"
  f=$(values "$name" "$block" "$line")
  out=$(helm template x "$CHART" -f "$f" 2>&1); rc=$?
  if [[ $rc -ne 0 && "$out" == *"quay"* && "$out" == *"password"* && "$out" != *"$TEST_VALUE"* ]]; then
    ok "schema: $block $label is refused"
  else
    bad "schema: $block $label is accepted or refused for another reason (rc=$rc)"
  fi
done

# 3. the same cases through the template's own check (the schema is skipped on purpose): the message names the key
for case in "db|missing|" "db|empty|password: \"\"" "redis|missing|" "redis|empty|password: \"\""; do
  block=${case%%|*}; rest=${case#*|}; label=${rest%%|*}; line=${rest#*|}
  key="quay.$block.creds.password"; [[ "$block" == db ]] && key="quay.db.creds.password"
  name="tpl-$block-$label"
  f=$(values "$name" "$block" "$line")
  out=$(helm template x "$CHART" -f "$f" --skip-schema-validation 2>&1); rc=$?
  if [[ $rc -ne 0 && "$out" == *"$key is required"* && "$out" != *"$TEST_VALUE"* ]]; then
    ok "template: $block $label fails with $key"
  else
    bad "template: $block $label does not fail with the key name (rc=$rc)"
  fi
done

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
