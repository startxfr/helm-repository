#!/usr/bin/env bash
# Tests (no helm, no cluster, no network) that cluster-kubevirt ships no VM password: no password hash ($1$, $5$, $6$ or $y$) and no
# clear password, in its values files, templates, examples and README, and no non-empty passwd key. A password of its own is set by the
# user of the chart, never by the chart.
# Usage: tests/kubevirt/no-password.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DIR=$ROOT/charts/cluster-kubevirt
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

hashes=$(grep -rlE '\$(1|5|6|y)\$' "$DIR" | wc -l)
if [[ "$hashes" -eq 0 ]]; then ok "no password hash in charts/cluster-kubevirt"; else bad "$hashes file(s) of charts/cluster-kubevirt hold a password hash"; fi

clear=$(grep -rniE 'user password is|secretdemerde|admin123' "$DIR" | wc -l)
if [[ "$clear" -eq 0 ]]; then ok "no clear password in charts/cluster-kubevirt"; else bad "$clear line(s) of charts/cluster-kubevirt name a clear password"; fi

set_pw=$(grep -rnE '^[[:space:]]*passwd:[[:space:]]*[^[:space:]]' "$DIR" | wc -l)
if [[ "$set_pw" -eq 0 ]]; then ok "no passwd key with a value"; else bad "$set_pw passwd key(s) with a value"; fi

locked=$(grep -rnE '^[[:space:]]*lock_passwd:[[:space:]]*false' "$DIR"/values*.yaml | wc -l)
if [[ "$locked" -eq 0 ]]; then ok "no values file unlocks a password login"; else bad "$locked values line(s) set lock_passwd to false without a password of their own"; fi

maint_key=$(grep -rlE 'ssh-(rsa|ed25519|ecdsa)[[:space:]]+[A-Za-z0-9+/=]{20,}[[:space:]]+dev@' "$DIR" | wc -l)
if [[ "$maint_key" -eq 0 ]]; then ok "no SSH key of the maintainer in charts/cluster-kubevirt"; else bad "$maint_key file(s) of charts/cluster-kubevirt hold the maintainer's SSH key"; fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
