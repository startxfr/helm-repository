#!/usr/bin/env bash
# Tests (no helm, no cluster, no network) that cluster-couchbase ships no password: no password with a value in its values files
# (active keys and commented examples alike), and no default on a password in its templates. The chart requires the password of its
# administrator and of its users (required), so a password of its own is set by the user of the chart.
# Usage: tests/couchbase/passwords.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DIR=$ROOT/charts/cluster-couchbase
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

# a password key with a value: a non-empty quoted string or an unquoted value; "" and a <placeholder> are allowed
VALUE_PAT='password:[[:space:]]*("[^"]+"|[^[:space:]"<#]+)'
with_value=$(grep -rnE "$VALUE_PAT" "$DIR"/values*.yaml | wc -l)
if [[ "$with_value" -eq 0 ]]; then ok "no password with a value in the values files"; else bad "$with_value line(s) of the values files hold a password value"; fi

default_pat='password[^|]*[|][[:space:]]*default'
with_default=$(grep -rnE "$default_pat" "$DIR/templates" | wc -l)
if [[ "$with_default" -eq 0 ]]; then ok "no default on a password in the templates"; else bad "$with_default template line(s) give a password a default"; fi

required=$(grep -rnE 'required \(printf "[^"]*password is required' "$DIR/templates" | wc -l)
if [[ "$required" -ge 2 ]]; then ok "the user and the administrator passwords are required"; else bad "fewer than two required password checks in the templates ($required)"; fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
