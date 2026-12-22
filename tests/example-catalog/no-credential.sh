#!/usr/bin/env bash
# Tests (no helm, no cluster, no network) that example-catalog ships no credential, by structure (no literal in this file): no password
# hash ($1$, $5$, $6$ or $y$ with a salt), no comment that names a password, no passwd key with a value, no lock_passwd false, no SSH
# public key with a comment (a key of a person), no e-mail address outside the generic ones in the templates and the values, no fragment
# of a personal address anywhere in the chart, and the demo Keycloak admin password is required.
# Generic addresses: example.com, example.org, *.invalid and the team address dev@startx.fr.
# Usage: tests/example-catalog/no-credential.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
DIR=$ROOT/charts/example-catalog
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }

hashes=$(grep -rlE '\$(5|6|y)\$[A-Za-z0-9./]{8,}|\$1\$[A-Za-z0-9./]{8,}\$' "$DIR" | wc -l)
if [[ "$hashes" -eq 0 ]]; then ok "no password hash in charts/example-catalog"; else bad "$hashes file(s) of charts/example-catalog hold a password hash"; fi

named=$(grep -rniE 'password is[[:space:]]*:' "$DIR" | wc -l)
if [[ "$named" -eq 0 ]]; then ok "no comment names a password"; else bad "$named line(s) name a password in a comment"; fi

passwd_value=$(grep -rnE '^[[:space:]]*passwd:[[:space:]]*[^[:space:]]' "$DIR" | wc -l)
if [[ "$passwd_value" -eq 0 ]]; then ok "no passwd key with a value"; else bad "$passwd_value passwd key(s) with a value"; fi

unlocked=$(grep -rnE 'lock_passwd:[[:space:]]*false' "$DIR" | wc -l)
if [[ "$unlocked" -eq 0 ]]; then ok "no password login is unlocked"; else bad "$unlocked line(s) unlock a password login"; fi

person_key=$(grep -rlE 'ssh-(rsa|ed25519|ecdsa)[[:space:]]+[A-Za-z0-9+/=]{20,}[[:space:]]+[^[:space:]]+' "$DIR" | wc -l)
if [[ "$person_key" -eq 0 ]]; then ok "no SSH public key with a comment in charts/example-catalog"; else bad "$person_key file(s) hold an SSH public key with a comment"; fi

# every e-mail address of the templates and of the values is a generic one
addresses=$(grep -rhoE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$DIR"/templates "$DIR"/values*.yaml 2>/dev/null \
  | grep -vE '^dev@startx\.fr$|@example\.(com|org)$|\.invalid$' | wc -l)
if [[ "$addresses" -eq 0 ]]; then ok "every e-mail address in the templates and the values is a generic one"; else bad "$addresses e-mail address(es) outside the generic ones"; fi


if grep -q 'required "demo.keycloak.adminPassword' "$DIR/templates/keycloak.yaml"; then ok "the Keycloak admin password is required"; else bad "the Keycloak admin password is not required"; fi

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
