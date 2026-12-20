#!/usr/bin/env bash
# Tests (real helm and real gpg in a throw-away GNUPGHOME with RSA keys generated here, real git in a throw-away repository, fake bucket,
# no network) of the key that signs the packages (ADR-0008, WP-0003): helm package --sign --key takes a user id, never a fingerprint, so the
# release checks BEFORE bumping that the pinned key is in the signing keyring and that the user id matches it alone, and checks AFTER each
# package that the .prov is signed by the pinned fingerprint, against the public keys of docs/pgp_keys.asc, which must hold the pin (it may hold more, during a rotation).
# Nothing of the owner's keyring is read: HOME and GNUPGHOME are temporary. Usage: tests/release/package-signer.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_REAL_GPG=yes FIXTURE_REAL_HELM=yes FIXTURE_S3=yes
export FIXTURE_REMOTES=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
cleanup() { [[ "${GNUPGHOME:-}" == "$W"/* ]] && gpgconf --kill all >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
for c in gpg gpgv gpgconf helm; do command -v "$c" >/dev/null 2>&1 || { echo "FAIL $c is not installed"; exit 1; }; done

gen() { gpg --batch --yes --quiet --pinentry-mode loopback --passphrase pw --quick-generate-key "$1" rsa3072 sign never >/dev/null 2>&1; }
fpr_all() { gpg --batch --with-colons --fingerprint --list-secret-keys "$1" 2>/dev/null | awk -F: '/^sec/ {s=1; next} s && /^fpr/ {print $10; s=0}'; }
gen "Release Owner <owner@example.com>"; gen "Release Owner <owner@example.com>"; gen "Other Maintainer <other@example.com>"; gen "Third Person <third@example.com>"
mapfile -t OWNERS < <(fpr_all owner@example.com)
OWNER=${OWNERS[0]}; OWNER2=${OWNERS[1]}; OTHER=$(fpr_all other@example.com); THIRD=$(fpr_all third@example.com)
check "[[ \${#OWNERS[@]} -eq 2 && -n '$OTHER' && -n '$THIRD' ]]" "four throw-away RSA keys were generated, two of them with the same user id"
echo pw > "$HOME/pass"
ring() { local name=$1; shift; gpg --batch --quiet --pinentry-mode loopback --passphrase pw --export-secret-keys "$@" > "$HOME/$name.gpg" 2>/dev/null; }
ring one "$OWNER"; ring several "$OWNER" "$OTHER" "$THIRD"; ring dup "$OWNER" "$OWNER2"; ring noowner "$OTHER" "$THIRD"
validsig() { gpgv --homedir "$W/home" --keyring "$W/pub.gpg" --status-fd 1 "$1" 2>/dev/null | awk '/VALIDSIG/ {print $NF}' | tail -1; }
gpg --batch --export "$OWNER" "$OTHER" > "$W/pub.gpg"

# a repository whose config signs with the given ring, user id and pin; docs/pgp_keys.asc holds the public keys given
setup() { # ring uid pin docs-fingerprints...
  local r=$1 uid=$2 pin=$3; shift 3
  mkrepo; reset_logs; rm -rf "$FAKE_S3_DIR"; mkdir -p "$FAKE_S3_DIR/sx-helm-repository-prod"
  sed -i "s/^SXHELM_SIGN=.*/SXHELM_SIGN=\"enabled\"/; s/^SXHELM_SIGN_KEY=.*/SXHELM_SIGN_KEY=\"$uid\"/; s#^SXHELM_SIGN_KEYRING=.*#SXHELM_SIGN_KEYRING=\"$HOME/$r.gpg\"#; s#^SXHELM_SIGN_KEYPASSPHRASEFILE=.*#SXHELM_SIGN_KEYPASSPHRASEFILE=\"$HOME/pass\"#; s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$pin\"/" "$W/repo/.tools/config"
  gpg --batch --armor --export "$@" > "$W/repo/docs/pgp_keys.asc"
  G add -A; G commit -q -m "signing setup" >/dev/null 2>&1
}
release() { run routerChartRelease demo auto 21.3.2 "signed"; }
bumped() { [[ "$(G rev-list --count HEAD)" -gt 2 ]]; }
# mkrepo writes r in its remote loop: a setup that names its ring r keeps it (the signing setup had its ring name overwritten by that loop)
keepscope() { local r=keep; mkrepo; [[ "$r" == keep ]]; }
check keepscope "mkrepo keeps the ring name r of its caller (the remote loop writes r)"

# 1. several keys in the keyring, only one has the user id and it is the pinned one: the package is signed by it and verified
setup several owner@example.com "$OWNER" "$OWNER" "$OTHER"
release > "$W/o1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(validsig $W/repo/.reposync/stable/demo-21.3.2.tgz.prov)\" == \"$OWNER\" ]]" "a keyring with several keys, one matching the user id and pinned: the package is signed by the pinned key (rc=$rc)"
check "grep -q 'the packages will be signed by $OWNER' '$W/o1' && grep -q 'demo-21.3.2.tgz.prov signed by $OWNER' '$W/o1' && [[ -e $FAKE_S3_DIR/sx-helm-repository-prod/stable/demo-21.3.2.tgz.prov ]]" "the pin is printed before the bump, the signer after the package, and the package and its provenance reach the bucket"

# 2. two keys carry the user id: stop before any bump
setup dup owner@example.com "$OWNER" "$OWNER" "$OWNER2"
release > "$W/o2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'must match the pinned key $OWNER alone' '$W/o2' && grep -q '$OWNER2' '$W/o2' && ! bumped && [[ \$(calls '$W/aws.log') -eq 0 ]] && [[ ! -e $W/repo/charts/demo-21.3.2.tgz ]]" "two keys with the same user id stop the release before any bump, naming both"

# 3. the pinned key is not in the keyring: stop before any bump
setup noowner owner@example.com "$OWNER" "$OWNER" "$OTHER"
release > "$W/o3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'does not hold the pinned key $OWNER' '$W/o3' && ! bumped && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a pinned key missing from the signing keyring stops the release before any bump"

# 4. the user id selects ANOTHER key than the pin: preflight stops; and if the check were skipped, the signer check removes the package
setup several other@example.com "$OWNER" "$OWNER" "$OTHER"
release > "$W/o4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'it matches: $OTHER' '$W/o4' && ! bumped && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a user id that selects another key than the pinned one stops the release before any bump"
run routerChartPackage demo release > "$W/o5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'has no good signature of the pinned key $OWNER' '$W/o5' && [[ ! -e $W/repo/charts/demo-21.3.1.tgz && ! -e $W/repo/charts/demo-21.3.1.tgz.prov ]] && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a package signed by another key than the pinned one is deleted with its provenance, nothing is uploaded"

# 5. the pinned public key is not in docs/pgp_keys.asc: stop before any bump (the key of the repository is the only reference)
setup several owner@example.com "$OWNER" "$OTHER"
release > "$W/o6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'docs/pgp_keys.asc does not hold the pinned key' '$W/o6' && ! bumped" "a pinned key that docs/pgp_keys.asc does not hold stops the release before any bump"

# 6. no pin: the key of git user.signingkey is the reference
setup several owner@example.com "" "$OWNER" "$OTHER"; G config user.signingkey "$OWNER"
release > "$W/o7" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(validsig $W/repo/.reposync/stable/demo-21.3.2.tgz.prov)\" == \"$OWNER\" ]]" "without a pin, user.signingkey is the reference and the package is signed by it (rc=$rc)"

# 7. package signing off: unsigned, said so
setup several owner@example.com "$OWNER" "$OWNER" "$OTHER"; sed -i 's/^SXHELM_SIGN=.*/SXHELM_SIGN="disabled"/' "$W/repo/.tools/config"; G commit -q -am off >/dev/null 2>&1
release > "$W/o8" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'UNSIGNED' '$W/o8' && [[ ! -e $W/repo/.reposync/stable/demo-21.3.2.tgz.prov ]]" "with SXHELM_SIGN disabled the package is unsigned and the release says UNSIGNED (rc=$rc)"

# 8. the repository itself: one fingerprint, pinned in one place, and docs/pgp_keys.asc holds it
PIN=FAC998719FEFFB2E03E119EE0F36B25015D3A34D
check "[[ \$(grep -c '^RELEASE_TAG_SIGNKEY=' '$ROOT/.tools/config') -eq 1 ]] && grep -q '^RELEASE_TAG_SIGNKEY=\"$PIN\"' '$ROOT/.tools/config' && ! grep -q '^SXHELM_SIGN_KEY=\"[0-9A-F]\\{16,\\}\"' '$ROOT/.tools/config'" ".tools/config pins $PIN once for the tags and the packages, and the package user id is not a second fingerprint"
real_ring=$( (export PROJECT_PATH=$ROOT PATH="$W/bin:$PATH"; set +u; source "$ROOT/.tools/cli"; releasePinnedKeyring "$PIN") 2>/dev/null )
check "[[ -s \"\$real_ring\" ]] && gpg --batch --show-keys --with-colons --with-fingerprint \"\$real_ring\" | grepq -q '^fpr:::::::::$PIN:'; rm -rf \"\$(dirname \"\${real_ring:-/nonexistent}\")\"" "docs/pgp_keys.asc of the repository holds the pinned key (and may hold more, for a rotation)"

# 8b. a flag in the environment never skips the preflight: the pin is not in the signing keyring, the release stops although the flag is set
setup noowner owner@example.com "$OWNER" "$OWNER" "$OTHER"
RELEASE_SIGNING_CHECKED=yes release > "$W/o9" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'does not hold the pinned key $OWNER' '$W/o9' && ! bumped" "RELEASE_SIGNING_CHECKED=yes in the environment does not skip the signing preflight"

# 8c. the pinned keyring is built without a gpg agent: a whole signed release leaves no temporary directory and no agent that serves one
mkdir -p "$W/tmp"
setup several owner@example.com "$OWNER" "$OWNER" "$OTHER"
TMPDIR="$W/tmp" release > "$W/o10" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(ls -A '$W/tmp' | grep -c '^tmp\.') -eq 0 ]] && ! pgrep -af 'gpg-agent|scdaemon|keyboxd|dirmngr' | grep -F -q '$W/tmp'" "a signed release leaves no temporary keyring directory and no gpg-agent, scdaemon or keyboxd serving one (rc=$rc)"
TMPDIR="$W/tmp" run releasePackageVerifySigner "$W/repo/.reposync/stable/demo-21.3.2.tgz.prov" "$OWNER" > "$W/o11" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(ls -A '$W/tmp' | grep -c '^tmp\.') -eq 0 ]] && ! pgrep -af 'gpg-agent|scdaemon|keyboxd|dirmngr' | grep -F -q '$W/tmp'" "right after a signer check no gpg-agent, scdaemon or keyboxd serving the removed directory is running (rc=$rc)"

# 9. nothing of the owner's keyring was touched, and no agent is left
check "[[ \"\$GNUPGHOME\" == '$W/gnupg' && \"\$HOME\" == '$W/home' ]]" "the keyring is the temporary one"
gpgconf --kill gpg-agent >/dev/null 2>&1; sleep 1
check "! ls '$GNUPGHOME'/S.gpg-agent* >/dev/null 2>&1" "the temporary gpg agent was stopped"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
