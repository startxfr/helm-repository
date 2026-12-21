#!/usr/bin/env bash
# Tests (real gpg in a throw-away GNUPGHOME with two keys generated here, real git in a throw-away repository, fake aws and helm, no
# network) of the signed release tag (ADR-0010, WP-0003 phase 0): the repository release signs its tag with the key of the release owner,
# verifies the signature against that key's fingerprint, and stops BEFORE bumping anything when it cannot sign. Nothing of the owner's
# keyring is read: HOME and GNUPGHOME are temporary, and the gpg agent started here is killed at the end.
# The fake git refuses and logs every push. Usage: tests/release/signed-tags.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_REAL_GPG=yes FIXTURE_S3=yes
export FIXTURE_REMOTES=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
# never stop an agent that is not the temporary one: the keyring of the owner must stay untouched
cleanup() { [[ "${GNUPGHOME:-}" == "$W"/* ]] && gpgconf --kill all >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
command -v gpg >/dev/null 2>&1 || { echo "FAIL gpg is not installed"; exit 1; }
command -v gpgconf >/dev/null 2>&1 || { echo "FAIL gpgconf is not installed"; exit 1; }
REALGPG=$(command -v gpg)

gen() { gpg --batch --quiet --passphrase '' --quick-generate-key "$1" ed25519 sign never >/dev/null 2>&1; }
fpr_of() { gpg --batch --with-colons --fingerprint --list-secret-keys "$1" 2>/dev/null | awk -F: '/^sec/ {s=1; next} s && /^fpr/ {print $10; exit}'; }
gen "Release Owner <owner@example.com>"; gen "Other Maintainer <other@example.com>"
OWNER=$(fpr_of owner@example.com); OTHER=$(fpr_of other@example.com)
check "[[ \"$OWNER\" =~ ^[0-9A-F]{40}\$ && \"$OTHER\" =~ ^[0-9A-F]{40}\$ && \"$OWNER\" != \"$OTHER\" ]]" "two distinct throw-away keys were generated in the temporary keyring"
# the tag is verified by gpgv against the docs/pgp_keys.asc of the repository (releaseTagVerify): it holds the two throw-away public keys
gpg --batch --armor --export "$OWNER" "$OTHER" > "$W/keys.asc"; export FIXTURE_PGP_KEYS="$W/keys.asc"

release() { RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto; }
pin() { sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$1\"/" "$W/repo/.tools/config"; G commit -q -am "pin the tag key"; }
rc_of_tag() { run "$@" > "$W/outv" 2>&1; echo $?; }
validsig() { G verify-tag --raw "$1" 2>&1 | awk '/VALIDSIG/ {print $NF}' | tail -1; }

# 1. key named by git user.signingkey (no pin): the tag is signed by the owner, verifies, and the fingerprint is printed first
mkrepo; reset_logs; G config user.signingkey "$OWNER"
release > "$W/out1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && G tag -v 21.3.2 >/dev/null 2>&1" "the release tag verifies with git tag -v (rc=$rc)"
check "[[ \"\$(validsig 21.3.2)\" == \"$OWNER\" ]]" "the tag is signed by the owner key (VALIDSIG primary fingerprint)"
check "grep -q 'will be signed by $OWNER' '$W/out1' && grep -q 'signed by $OWNER and verified' '$W/out1'" "the fingerprint is printed before the release and after the tag"
check "[[ \"\$(G cat-file -t 21.3.2)\" == tag ]] && ! G tag -l --format='%(contents)' 21.3.2 | grepq -q UNSIGNED" "the tag is an annotated tag without the UNSIGNED marker"
check "[[ \$(calls '$W/push.log') -ge 2 ]] && ! grep -v 'push \(origin\|gitlab\)' '$W/push.log' | grepq -q ." "the pushes went to origin and gitlab only, refused by the fake git"

# 2. the key pinned in .tools/config (full fingerprint)
mkrepo; reset_logs; pin "$OWNER"
release > "$W/out2" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(validsig 21.3.2)\" == \"$OWNER\" ]]" "a fingerprint pinned in .tools/config signs the tag (rc=$rc)"

# 2b. the read-only verb checks the same tag; a tag whose text was changed after the signature (same signature block) is refused
rc=$(rc_of_tag routerVerifyTag 21.3.2); check "[[ $rc -eq 0 ]] && grep -q 'good signature of $OWNER' '$W/outv'" "verify-tag accepts the tag that the release made (rc=$rc)"
raw=$(G cat-file tag 21.3.2); tampered=${raw/$'\n\n'/$'\n\nTAMPERED '}
G update-ref refs/tags/21.3.2 "$(printf '%s\n' "$tampered" | G hash-object -t tag -w --stdin)"
rc=$(rc_of_tag routerVerifyTag 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'no single good signature' '$W/outv'" "a tag whose text was changed after it was signed is refused (rc=$rc)"

# 3. a tag signed by ANOTHER key of the same keyring is refused: a wrapper makes gpg sign with the other key whatever git asks
mkrepo; reset_logs; pin "$OWNER"
cat > "$W/bin/gpg" <<S
#!/usr/bin/env bash
args=()
# only the signature made for git tag (-bsau <key>) is redirected: looking the key up must still find the owner key
[[ " \$* " == *" -bsau "* ]] && swap=yes || swap=no
for a in "\$@"; do [[ "\$swap" == yes && "\$a" == "$OWNER" ]] && a="$OTHER"; args+=("\$a"); done
exec "$REALGPG" "\${args[@]}"
S
chmod +x "$W/bin/gpg"
release > "$W/out3" 2>&1; rc=$?
rm -f "$W/bin/gpg"
check "[[ $rc -ne 0 ]] && grep -q 'signed by $OTHER, not by $OWNER' '$W/out3' && [[ -z \"\$(G tag -l 21.3.2)\" ]] && grep -q 'the local tag 21.3.2 was removed' '$W/out3' && [[ \$(calls '$W/push.log') -eq 0 ]]" "3a. readable remotes without that tag: a tag signed by another key of the keyring is refused, deleted and not pushed"

# 3b. the same wrong signature while a remote cannot be read at that moment (the wrapper breaks the gitlab remote when it signs, after the checks
# of the start): the tag is refused and never pushed, but it is LEFT IN PLACE with the printed message, nothing is decided from a doubt
# (owner decision of 2026-12-18: releaseTagDropOwn removes only a tag that every remote could be read and none has)
mkrepo; reset_logs; pin "$OWNER"
cat > "$W/bin/gpg" <<S
#!/usr/bin/env bash
args=()
[[ " \$* " == *" -bsau "* ]] && swap=yes || swap=no
[[ "\$swap" == yes ]] && "$REALGIT" -C "$W/repo" remote set-url gitlab "$W/no-such-remote.git"
for a in "\$@"; do [[ "\$swap" == yes && "\$a" == "$OWNER" ]] && a="$OTHER"; args+=("\$a"); done
exec "$REALGPG" "\${args[@]}"
S
chmod +x "$W/bin/gpg"
release > "$W/out3b" 2>&1; rc=$?
rm -f "$W/bin/gpg"
check "[[ $rc -ne 0 ]] && grep -q 'signed by $OTHER, not by $OWNER' '$W/out3b' && grep -q 'cannot read the tags of gitlab: the local tag 21.3.2 is left in place' '$W/out3b' && [[ -n \"\$(G tag -l 21.3.2)\" ]] && [[ \$(calls '$W/push.log') -eq 0 ]]" "3b. a remote that cannot be read: the same tag is refused, LEFT IN PLACE with the message, and not pushed"

# 4. stops before anything is bumped: unknown key, no key at all, a pin that is not a fingerprint
mkrepo; reset_logs; G config user.signingkey "0123456789ABCDEF0123456789ABCDEF01234567"
release > "$W/out4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'no secret key for' '$W/out4' && [[ \$(G rev-list --count HEAD) -eq 1 ]] && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a user.signingkey without a secret key stops the release before any bump"
mkrepo; reset_logs
release > "$W/out5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'no key for the release tag' '$W/out5' && [[ \$(G rev-list --count HEAD) -eq 1 ]]" "no key at all (no pin, no user.signingkey) stops the release before any bump"
mkrepo; reset_logs; pin "owner@example.com"
release > "$W/out6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'must be a full 40 character fingerprint' '$W/out6' && [[ \$(G rev-list --count HEAD) -eq 2 ]]" "a pin that is not a full fingerprint stops the release before any bump"
mkrepo; reset_logs; pin "$OTHER"; G config user.signingkey "$OWNER"
release > "$W/out6b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(validsig 21.3.2)\" == \"$OTHER\" ]]" "the pin wins over user.signingkey (rc=$rc)"

# 5. the escape: environment only, UNSIGNED in the tag, a warning on every step
mkrepo; reset_logs
RELEASE_UNSIGNED_TAG=yes release > "$W/out7" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! G tag -v 21.3.2 >/dev/null 2>&1 && G tag -l --format='%(contents)' 21.3.2 | grepq -q 'UNSIGNED' && grep -c 'UNSIGNED' '$W/out7' | grepq -q '[2-9]'" "RELEASE_UNSIGNED_TAG=yes gives an UNSIGNED tag, said in its message and warned about at the start and at the tag"
check "grep -q '^RELEASE_TAG_SIGN=\"enabled\"' '$ROOT/.tools/config' && ! grep -v '^[[:space:]]*#' '$ROOT/.tools/config' | grepq -q 'RELEASE_UNSIGNED_TAG'" "the default is enabled and the escape is not set in .tools/config (comments aside)"

# 6. nothing of the keyring of the owner was touched, and the agent is stopped
check "[[ -d '$GNUPGHOME' && \"\$GNUPGHOME\" == '$W/gnupg' && \"\$HOME\" == '$W/home' ]] && [[ ! -s '$W/gpg.log' ]]" "the keyring is the temporary one (GNUPGHOME and HOME under $W)"
check "[[ ! -s '$W/aws.log' ]] || ! grep -v '^aws s3 ls\|^aws s3api \(head-object\|put-object\|list-objects-v2\)\|^aws s3 sync' '$W/aws.log' | grepq -q ." "the fake aws saw no command other than s3 ls, cp or sync"
gpgconf --kill gpg-agent >/dev/null 2>&1; sleep 1
check "! ls '$GNUPGHOME'/S.gpg-agent* >/dev/null 2>&1" "the temporary gpg agent was stopped (no agent socket left)"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
