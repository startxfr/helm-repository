#!/usr/bin/env bash
# Tests (real git in a throw-away repository, the PUBLIC key of docs/pgp_keys.asc passed through the real gpg to build the keyring, no secret key, no
# network) of the check of a release tag and of a package signature: releaseTagVerify, releaseVerifyStatus, releasePackageVerifySigner, releaseTagCreate and
# the read-only verb verify-tag. The signature is verified by gpgv against docs/pgp_keys.asc, never by git tag -v (which runs the gpg.program of the git
# config), the signer must be the pinned key itself, and the signed text must name the tag and the commit it points to.
# Two kinds of case: the REAL gpgv on the real public tag object 21.3.501 (tests/release/fixtures), and a fake gpgv, put in place of the function
# releaseGpgv inside the test's own shell, that answers what each case needs. A new real signature cannot be made here without a gpg agent:
# tests/release/signed-tags.sh makes real ones and is run by the release owner. Usage: tests/release/tag-verify.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_REAL_GPG=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
cleanup() { [[ "${GNUPGHOME:-}" == "$W"/* ]] && gpgconf --kill all >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
for c in gpg gpgv gpgconf; do command -v "$c" >/dev/null 2>&1 || { echo "FAIL $c is not installed"; exit 1; }; done
[[ -x /usr/bin/gpgv ]] || { echo "FAIL /usr/bin/gpgv is not installed"; exit 1; }

PIN=$(sed -n 's/^RELEASE_TAG_SIGNKEY="\([0-9A-F]\{40\}\)".*/\1/p' "$ROOT/.tools/config")      # the public key of the repository: only its PUBLIC part is used here
OTHER=0123456789ABCDEF0123456789ABCDEF01234567
REAL_TAG=21.3.501; REAL_COMMIT=fc006a60572e6173039c63b8f169cbf58ce2476d
check "[[ \"$PIN\" =~ ^[0-9A-F]{40}\$ ]]" "the pinned fingerprint is read from .tools/config"
mkrepo
cp "$ROOT/docs/pgp_keys.asc" "$W/repo/docs/pgp_keys.asc"
sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$PIN\"/" "$W/repo/.tools/config"
G add -A; G commit -q -m "pin and public keys"
COMMIT=$(G rev-parse HEAD); OTHERCOMMIT=$(G rev-parse HEAD~1)
PWN="$W/pwned"; mkdir -p "$W/tmp"
# remotes that hold nothing: releaseTagDropOwn reads them with ls-remote
for r in origin gitlab; do "$REALGIT" init -q --bare "$W/remote-$r"; G remote add "$r" "$W/remote-$r"; done

# a fake gpgv: logs, keeps the files it was given, and answers what FAKE_GPGV_MODE says (class FAKE_GPGV_CLASS, hash FAKE_GPGV_HASH)
cat > "$W/gpgv-fake" <<S
#!/usr/bin/env bash
echo "gpgv \$*" >> "$W/gpgv.log"
sig=\${@: -2:1}; payload=\${@: -1}
[[ -f "\$payload" ]] && cp "\$payload" "$W/gpgv.payload"; cp "\$sig" "$W/gpgv.sig" 2>/dev/null
cls=\${FAKE_GPGV_CLASS:-00}; hash=\${FAKE_GPGV_HASH:-10}
valid() { echo "[GNUPG:] VALIDSIG \${2:-\$1} 2026-12-18 1766000000 0 4 0 22 \$hash \$cls \$1"; }   # primary [signing key]
case "\${FAKE_GPGV_MODE:-good}" in
  good)    echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  other)   echo "[GNUPG:] GOODSIG 0123456789ABCDEF Other"; valid $OTHER;;
  subkey)  echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN 4004000000000000000000000000000000000AA0;;
  bad)     echo "[GNUPG:] BADSIG 0F36B25015D3A34D Release Owner"; exit 1;;
  expkey)  echo "[GNUPG:] EXPKEYSIG 0F36B25015D3A34D Release Owner"; echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  revkey)  echo "[GNUPG:] REVKEYSIG 0F36B25015D3A34D Release Owner"; echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  expsig)  echo "[GNUPG:] EXPSIG 0F36B25015D3A34D Release Owner"; echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  errsig)  echo "[GNUPG:] ERRSIG 0F36B25015D3A34D 22 10 00 1766000000 9 $PIN"; echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  two)     echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN; echo "[GNUPG:] GOODSIG 0123456789ABCDEF Other"; valid $OTHER;;
  twogood) echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN;;
  nopub)   echo "[GNUPG:] ERRSIG 0F36B25015D3A34D 22 10 00 1766000000 9 $PIN"; echo "[GNUPG:] NO_PUBKEY 0F36B25015D3A34D"; exit 2;;
  rc1)     echo "[GNUPG:] GOODSIG 0F36B25015D3A34D Release Owner"; valid $PIN; exit 1;;
  none)    exit 0;;
esac
exit 0
S
chmod +x "$W/gpgv-fake"
# run a function of the cli with the fake in place of releaseGpgv (and, for the creation, a fingerprint that needs no secret key)
with_fake() { releaseGpgv() { "$W/gpgv-fake" "$@"; }; "$@"; }
with_fake_signer() { releaseGpgv() { "$W/gpgv-fake" "$@"; }; releaseTagFingerprint() { echo "$PIN"; }; "$@"; }
# git tag -u calls this program (--status-fd=2 -bsau KEY, the text on stdin) in place of gpg: it makes a signature block that only the fake gpgv accepts
cat > "$W/fake-sign" <<S
#!/usr/bin/env bash
cat > /dev/null
printf -- '-----BEGIN PGP SIGNATURE-----\n\nZmFrZXNpZ25hdHVyZQ==\n=abcd\n-----END PGP SIGNATURE-----\n'
echo "[GNUPG:] SIG_CREATED D 22 8 00 1766000000 $PIN" >&2
S
chmod +x "$W/fake-sign"
verify()      { TMPDIR="$W/tmp" run with_fake releaseTagVerify "$@"; }
verify_real() { TMPDIR="$W/tmp" run releaseTagVerify "$@"; }
rc_of() { "$@" > "$W/out" 2>&1; echo $?; }

SIGBLOCK=$'-----BEGIN PGP SIGNATURE-----\n\niQEzBAABCAAdFiEE\n=abcd\n-----END PGP SIGNATURE-----'
# mktag REF NAME OBJECT TYPE [SIGNED] [AFTER]: an annotated tag object (a signature block when SIGNED is yes, AFTER appended after it), under refs/tags/REF
mktag() {
  local ref=$1 name=$2 obj=$3 type=$4 signed=${5:-yes} after=${6:-} body sha
  body=$(printf 'object %s\ntype %s\ntag %s\ntagger Release Owner <owner@example.com> 1766000000 +0000\n\n[release/%s] test' "$obj" "$type" "$name" "$name")
  EXPECTED_PAYLOAD="$body"$'\n'
  [[ "$signed" == yes ]] && body="$body"$'\n'"$SIGBLOCK"
  [[ -n "$after" ]] && body="$body"$'\n'"$after"
  sha=$(printf '%s\n' "$body" | G hash-object -t tag -w --stdin) && G update-ref "refs/tags/$ref" "$sha"
}

# 1. a good signature of the pinned key on the right tag and commit
mktag 21.3.2 21.3.2 "$COMMIT" commit
: > "$W/gpgv.log"; export FAKE_GPGV_MODE=good
rc=$(rc_of verify 21.3.2 "$PIN" "$COMMIT")
check "[[ $rc -eq 0 ]] && grep -q 'good signature of $PIN, names the commit $COMMIT' '$W/out'" "a good signature of the pinned key, on the tag and the commit that are named, is accepted (rc=$rc)"
check "[[ \"\$(cat '$W/gpgv.payload'; echo x)\" == \"\$EXPECTED_PAYLOAD\"x ]] && head -1 '$W/gpgv.sig' | grep -q '^-----BEGIN PGP SIGNATURE-----\$' && ! grep -q 'object ' '$W/gpgv.sig'" "gpgv gets the signed text (everything before the signature block) and the signature block, nothing else"
check "grep -q -- '--keyring [^ ]*pinned.gpg' '$W/gpgv.log' && grep -q -- '--status-fd 1' '$W/gpgv.log' && [[ \$(calls '$W/gpgv.log') -eq 1 ]]" "gpgv runs once, with the keyring built from docs/pgp_keys.asc and its status on a descriptor"
rc=$(rc_of verify 21.3.2 "${PIN,,}" "$COMMIT"); check "[[ $rc -eq 0 ]]" "the pin may be given in lower case (rc=$rc)"
rc=$(rc_of verify 21.3.2 "$PIN"); check "[[ $rc -eq 0 ]]" "without an expected commit the tag is still checked for a commit (rc=$rc)"

# 2. what gpgv may answer: anything but one good signature of the pinned key itself, class 00, SHA-256 or stronger, is refused
for mode in other subkey bad expkey revkey expsig errsig two twogood nopub rc1 none; do
  rc=$(FAKE_GPGV_MODE=$mode rc_of verify 21.3.2 "$PIN" "$COMMIT")
  check "[[ $rc -ne 0 ]] && ! grep -q 'good signature of $PIN, names' '$W/out'" "refused with gpgv answering '$mode' (rc=$rc)"
done
rc=$(FAKE_GPGV_MODE=other rc_of verify 21.3.2 "$PIN" "$COMMIT")
check "[[ $rc -ne 0 ]] && grep -q 'signed by $OTHER, not by $PIN' '$W/out'" "a good signature of another key says who signed (rc=$rc)"
rc=$(FAKE_GPGV_MODE=subkey rc_of verify 21.3.2 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'made by the subkey' '$W/out'" "a signature made by a subkey of the pinned key is refused (rc=$rc)"
rc=$(FAKE_GPGV_CLASS=01 rc_of verify 21.3.2 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'signature class 01, not 00' '$W/out'" "a text signature (class 01) on a tag is refused (rc=$rc)"
rc=$(FAKE_GPGV_HASH=2 rc_of verify 21.3.2 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'weaker than SHA-256' '$W/out'" "a SHA-1 signature is refused (rc=$rc)"
rc=$(FAKE_GPGV_HASH=8 rc_of verify 21.3.2 "$PIN" "$COMMIT"); check "[[ $rc -eq 0 ]]" "a SHA-256 signature is accepted (rc=$rc)"

# 3. the object that is checked
mktag 21.3.3 21.3.3 "$COMMIT" commit; : > "$W/gpgv.log"
G tag light "$COMMIT" 2>/dev/null
rc=$(rc_of verify light "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not an annotated tag' '$W/out' && [[ ! -s '$W/gpgv.log' ]]" "a lightweight tag is refused before gpgv runs (rc=$rc)"
rc=$(rc_of verify 9.9.9 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not an annotated tag' '$W/out'" "a tag that does not exist is refused (rc=$rc)"
mktag 21.3.4 21.3.4 "$COMMIT" commit no; : > "$W/gpgv.log"
rc=$(rc_of verify 21.3.4 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out' && [[ ! -s '$W/gpgv.log' ]]" "an annotated tag with no signature is refused before gpgv runs (rc=$rc)"
mktag 21.3.5 21.3.9 "$COMMIT" commit
rc=$(rc_of verify 21.3.5 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag' '$W/out'" "a signed text that names another tag (a signed tag moved to another name) is refused (rc=$rc)"
mktag 21.3.6 21.3.6 "$OTHERCOMMIT" commit
rc=$(rc_of verify 21.3.6 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'names the commit $OTHERCOMMIT, not $COMMIT' '$W/out'" "a signed text that names another commit than the expected one is refused (rc=$rc)"
TREE=$(G rev-parse "HEAD^{tree}"); mktag 21.3.7 21.3.7 "$TREE" tree
rc=$(rc_of verify 21.3.7 "$PIN" ""); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag and a commit' '$W/out'" "a signed tag of a tree is refused (rc=$rc)"
# data after the signature block, and a second kind of signature: git reads the LAST block, gpgv ignores what follows the first
: > "$W/gpgv.log"
mktag 21.3.13 21.3.13 "$COMMIT" commit yes $'-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----'
rc=$(rc_of verify 21.3.13 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out' && [[ ! -s '$W/gpgv.log' ]]" "an SSH signature block after a good PGP one is refused before gpgv runs (rc=$rc)"
mktag 21.3.14 21.3.14 "$COMMIT" commit yes $'-----BEGIN SIGNED MESSAGE-----\nMIIB\n-----END SIGNED MESSAGE-----'
rc=$(rc_of verify 21.3.14 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "an X.509 block after the PGP one is refused (rc=$rc)"
mktag 21.3.15 21.3.15 "$COMMIT" commit yes 'one line of unsigned text'
rc=$(rc_of verify 21.3.15 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "a line of unsigned text after the signature block is refused (rc=$rc)"
mktag 21.3.16 21.3.16 "$COMMIT" commit yes $'-----BEGIN PGP SIGNATURE-----\n\nQUJD\n-----END PGP SIGNATURE-----'
rc=$(rc_of verify 21.3.16 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "a second PGP signature block is refused (rc=$rc)"
body=$(printf 'object %s\ntype commit\ntag 21.3.17\ntagger Release Owner <owner@example.com> 1766000000 +0000\n\nmessage\n-----BEGIN PGP MESSAGE-----\nx\n%s' "$COMMIT" "$SIGBLOCK")
printf '%s\n' "$(printf '%s\n' "$body" | G hash-object -t tag -w --stdin)" > "$W/repo/.git/refs/tags/21.3.17"
rc=$(rc_of verify 21.3.17 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "a line that starts another kind of block inside the message is refused (rc=$rc)"
# a tag object with no `tag` header whose message carries a line that looks like one (made with --literally: git would refuse it)
body=$(printf 'object %s\ntype commit\ntagger Release Owner <owner@example.com> 1766000000 +0000\n\ntag 21.3.12\n%s' "$COMMIT" "$SIGBLOCK")
printf '%s\n' "$(printf '%s\n' "$body" | G hash-object --literally -t tag -w --stdin)" > "$W/repo/.git/refs/tags/21.3.12"   # update-ref refuses a malformed tag object
rc=$(rc_of verify 21.3.12 "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag\\|not the object that its ref names' '$W/out'" "a tag object without a tag header, whose message has a line that looks like one, is refused (rc=$rc)"
# a replace ref set on the tag object does not change what is read
mktag 21.3.18 21.3.18 "$COMMIT" commit
G replace -f "$(G rev-parse refs/tags/21.3.18)" "$(G rev-parse refs/tags/21.3.4)" 2>/dev/null
rc=$(rc_of verify 21.3.18 "$PIN" "$COMMIT"); check "[[ $rc -eq 0 ]] && grep -q 'good signature of' '$W/out'" "a replace ref set on the tag object does not change the object that is verified (rc=$rc)"
G for-each-ref --format='%(refname)' refs/replace | while read -r r; do G update-ref -d "$r"; done

# 4. the pin
rc=$(rc_of verify 21.3.2 "abc" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'no pinned full fingerprint' '$W/out'" "a pin that is not a full fingerprint is refused (rc=$rc)"
: > "$W/gpgv.log"; rc=$(rc_of verify 21.3.2 "$OTHER" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'does not hold the pinned key $OTHER' '$W/out' && [[ \$(calls '$W/gpgv.log') -eq 0 ]]" "a pin that docs/pgp_keys.asc does not hold is refused before gpgv runs (rc=$rc)"

# 5. git and its configuration play no part: a hostile gpg.program, gpg.format and ssh program are never run
printf '#!/bin/sh\ntouch "%s"\nexit 0\n' "$PWN" > "$W/pwn-gpg"; chmod +x "$W/pwn-gpg"
G config gpg.program "$W/pwn-gpg"; G config gpg.openpgp.program "$W/pwn-gpg"; G config gpg.ssh.program "$W/pwn-gpg"; G config gpg.format openpgp
rc=$(FAKE_GPGV_MODE=good rc_of verify 21.3.2 "$PIN" "$COMMIT")
check "[[ $rc -eq 0 && ! -e '$PWN' ]]" "a gpg.program set in the git config is never run: the tag is not checked by git (rc=$rc)"
G config --unset gpg.program; G config --unset gpg.openpgp.program; G config --unset gpg.ssh.program; G config --unset gpg.format

# 6. the REAL gpgv and the REAL public tag 21.3.501 (the object of the fixture: signed text, signature block of the key of the repository)
OBJ=$(G hash-object -t tag -w "$ROOT/tests/release/fixtures/tag-$REAL_TAG.object")
real_tag() { printf '%s\n' "$2" > "$W/repo/.git/refs/tags/$1"; }
real_tag "$REAL_TAG" "$OBJ"
rc=$(rc_of verify_real "$REAL_TAG" "$PIN" "$REAL_COMMIT"); check "[[ $rc -eq 0 ]] && grep -q 'good signature of $PIN, names the commit $REAL_COMMIT' '$W/out'" "the real gpgv accepts the real signed tag $REAL_TAG against docs/pgp_keys.asc (rc=$rc)"
rc=$(rc_of verify_real "$REAL_TAG" "$PIN" "$COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not $COMMIT' '$W/out'" "and refuses it for another commit (rc=$rc)"
raw=$(cat "$ROOT/tests/release/fixtures/tag-$REAL_TAG.object")
variant() {   # variant NAME TEXT: the real object with a change, stored under the ref NAME
  local sha; sha=$(printf '%s\n' "$2" | G hash-object -t tag -w --stdin) && real_tag "$1" "$sha"
}
variant 21.3.501-tampered "${raw/stable release/stable releaze}"
rc=$(rc_of verify_real 21.3.501-tampered "$PIN" "$REAL_COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag' '$W/out' || { [[ $rc -ne 0 ]] && grep -q 'no single good signature' '$W/out'; }" "a tag whose text was changed after it was signed does not verify (rc=$rc)"
variant 21.3.501-ssh "$raw"$'\n-----BEGIN SSH SIGNATURE-----\nU1NIU0lH\n-----END SSH SIGNATURE-----'
rc=$(rc_of verify_real 21.3.501-ssh "$PIN" "$REAL_COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "the real tag with an SSH signature block appended is refused (rc=$rc)"
variant 21.3.501-tail "$raw"$'\nunsigned line'
rc=$(rc_of verify_real 21.3.501-tail "$PIN" "$REAL_COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'not exactly a signed text' '$W/out'" "the real tag with one unsigned line appended is refused (rc=$rc)"
real_tag 21.3.9 "$OBJ"
rc=$(rc_of verify_real 21.3.9 "$PIN" "$REAL_COMMIT"); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag' '$W/out'" "the real signed tag object stored under another tag name is refused (rc=$rc)"
rc=$(rc_of verify_real "$REAL_TAG" "$OTHER" "$REAL_COMMIT"); check "[[ $rc -ne 0 ]]" "the real tag against another pin is refused (rc=$rc)"

# 7. the creation: the commit is resolved once, the tag is verified, a tag that fails is removed only when it is this run's own and no remote has it
create() { TMPDIR="$W/tmp" run with_fake_signer releaseTagCreate "$@"; }
G config gpg.program "$W/fake-sign"
rc=$(rc_of create 21.4.0 devel "[release/21.4.0] stable release")
check "[[ $rc -eq 0 ]] && grep -q 'tag 21.4.0 signed by $PIN and verified' '$W/out' && [[ \"\$(G rev-parse '21.4.0^{commit}')\" == \"\$(G rev-parse devel)\" ]]" "releaseTagCreate makes a tag on the commit that the name resolves to, and verifies it (rc=$rc)"
rc=$(FAKE_GPGV_MODE=other rc_of create 21.4.1 devel "[release/21.4.1] stable release")
check "[[ $rc -ne 0 ]] && grep -q 'does not verify' '$W/out' && grep -q 'was removed' '$W/out' && [[ -z \"\$(G tag -l 21.4.1)\" ]]" "a tag signed by another key is refused and its own local tag removed (rc=$rc)"
rc=$(rc_of create 21.4.2 nonexistent-branch "[release/21.4.2] stable release")
check "[[ $rc -ne 0 ]] && grep -q 'does not resolve to a commit: no tag made' '$W/out' && [[ -z \"\$(G tag -l 21.4.2)\" ]]" "a name that does not resolve to a commit stops before any tag is made (rc=$rc)"
rc=$(rc_of create 21.4.3 devel $'[release/21.4.3] x\n-----BEGIN PGP SIGNATURE-----')
check "[[ $rc -ne 0 ]] && grep -q 'starts a signature block' '$W/out' && [[ -z \"\$(G tag -l 21.4.3)\" ]]" "a message with a line that starts a signature block makes no tag (rc=$rc)"
G tag -a -m x 21.4.4 devel; "$REALGIT" -C "$W/repo" push -q "$W/remote-gitlab" refs/tags/21.4.4 2>/dev/null; G tag -d 21.4.4 >/dev/null
rc=$(FAKE_GPGV_MODE=other rc_of create 21.4.4 devel "[release/21.4.4] stable release")
check "[[ $rc -ne 0 ]] && grep -q 'already has a tag 21.4.4' '$W/out' && [[ -n \"\$(G tag -l 21.4.4)\" ]]" "a tag that a remote already has is never removed (rc=$rc)"
G remote set-url origin "$W/does-not-exist"
rc=$(FAKE_GPGV_MODE=other rc_of create 21.4.5 devel "[release/21.4.5] stable release")
check "[[ $rc -ne 0 ]] && grep -q 'cannot read the tags of origin' '$W/out' && [[ -n \"\$(G tag -l 21.4.5)\" ]]" "when a remote cannot be read, the tag is left in place (rc=$rc)"
G remote set-url origin "$W/remote-origin"
G config --unset gpg.program

# 8. the package signature: the same strict reading of the answer, class 01 (a clear signed text)
printf 'fake provenance\n' > "$W/demo-21.3.2.tgz.prov"
prov() { TMPDIR="$W/tmp" run with_fake releasePackageVerifySigner "$W/demo-21.3.2.tgz.prov" "$@"; }
rc=$(FAKE_GPGV_CLASS=01 rc_of prov "$PIN"); check "[[ $rc -eq 0 ]] && grep -q 'signed by $PIN' '$W/out'" "a package signature of the pinned key (class 01) is accepted (rc=$rc)"
rc=$(rc_of prov "$PIN"); check "[[ $rc -ne 0 ]] && grep -q 'signature class 00, not 01' '$W/out'" "a package signature of class 00 is refused (rc=$rc)"
for mode in other subkey bad twogood rc1 none; do
  rc=$(FAKE_GPGV_CLASS=01 FAKE_GPGV_MODE=$mode rc_of prov "$PIN"); check "[[ $rc -ne 0 ]] && grep -q 'has no good signature of the pinned key $PIN' '$W/out'" "a package signature answered '$mode' is refused with the usual message (rc=$rc)"
done

# 9. the read-only verb
sed_pin() { sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$1\"/" "$W/repo/.tools/config"; }
vt() { TMPDIR="$W/tmp" run with_fake routerVerifyTag "$@"; }
# TAG1: the accepted case needs a commit that holds its own version in .tools/repo-release, and master and stable at it
printf '21.3.2\n' > "$W/repo/.tools/repo-release"; G add -- .tools/repo-release; G commit -q -m "[chart/demo] 21.3.1 → 21.3.2 : test release"; V2=$(G rev-parse HEAD)
G update-ref refs/heads/master "$V2"; G update-ref refs/heads/stable "$V2"; mktag 21.3.2 21.3.2 "$V2" commit
rc=$(rc_of vt 21.3.2); check "[[ $rc -eq 0 ]] && grep -q 'names the commit $V2' '$W/out' && grep -q 'against the pin $PIN' '$W/out' && grep -q 'remotes are not read' '$W/out' && grep -q 'holds 21.3.2 in .tools/repo-release' '$W/out'" "verify-tag accepts a local tag of the pinned key, says which pin and that the remotes are not read (rc=$rc)"
rc=$(rc_of vt 9.9.9); check "[[ $rc -ne 0 ]] && grep -q 'no local tag 9.9.9' '$W/out'" "verify-tag refuses a tag that is not in the repository (rc=$rc)"
mktag 21.3.10 21.3.10 "$OTHERCOMMIT" commit; G update-ref refs/tags/21.3.11 "$(G rev-parse refs/tags/21.3.10)"
rc=$(rc_of vt 21.3.11); check "[[ $rc -ne 0 ]] && grep -q 'does not name this tag' '$W/out'" "verify-tag refuses a signed tag object that was re-pointed under another name (rc=$rc)"
sed_pin "$OTHER"; rc=$(rc_of vt 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'differs from HEAD' '$W/out'" "verify-tag refuses a pin that is not the committed one (rc=$rc)"
G checkout -q -- .tools/config
# a hidden edit (assume-unchanged, skip-worktree) of the pin or of the keys: git diff says nothing, the blob comparison does
sed_pin "$PIN"; G commit -q --allow-empty -m "pin back"; G update-index --assume-unchanged .tools/config; sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$OTHER\"/" "$W/repo/.tools/config"
rc=$(rc_of vt 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'differs from HEAD' '$W/out'" "verify-tag refuses a pin edited under assume-unchanged (rc=$rc)"
G update-index --no-assume-unchanged .tools/config; G checkout -q -- .tools/config
G update-index --skip-worktree docs/pgp_keys.asc; printf '\n# hidden\n' >> "$W/repo/docs/pgp_keys.asc"
rc=$(rc_of vt 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'differs from HEAD' '$W/out'" "verify-tag refuses public keys edited under skip-worktree (rc=$rc)"
G update-index --no-skip-worktree docs/pgp_keys.asc; G checkout -q -- docs/pgp_keys.asc
sed_pin ""; G commit -q -am "no pin"; rc=$(rc_of vt 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'is not a full fingerprint' '$W/out'" "verify-tag without a pinned key in .tools/config refuses (rc=$rc)"
G reset -q --hard HEAD~1
rc=$(rc_of vt 21.3.2); check "[[ $rc -eq 0 ]]" "and accepts again once the pin is back (rc=$rc)"
rc=$(rc_of vt "$REAL_TAG"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "verify-tag on a tag whose commit is not in the repository stops (rc=$rc)"

# 9b. TAG1 v2 (advanced): verify-tag checks what holds over time: the commit holds its version in .tools/repo-release, and both sets of master (the changes of
# .tools/repo-release to the version, and the chart release commits "[chart/<x>] a → version : …") are ancestors of it. The stable tip is NOT checked here:
# tag-stable checks it before it makes the tag. The side commits below carry a chart release subject, as a release commit does.
side() { local idx=$W/side.idx blob tree; rm -f "$idx"; GIT_INDEX_FILE=$idx G read-tree "$2" && blob=$(printf '%s\n' "$1" | G hash-object -w --stdin) && GIT_INDEX_FILE=$idx G update-index --add --cacheinfo "100644,$blob,.tools/repo-release" && tree=$(GIT_INDEX_FILE=$idx G write-tree) && rm -f "$idx" && G commit-tree "$tree" -p "$2" -m "${3:-[chart/demo] x → $1 : test release}"; }
M5=$(side 21.3.5 "$V2"); G update-ref refs/heads/master "$M5"
# today's case in miniature: a tag on an older commit that verifies by signature, named for a version that master sets later
mktag 21.3.5 21.3.5 "$V2" commit
rc=$(rc_of vt 21.3.5); check "[[ $rc -ne 0 ]] && grep -q 'not 21.3.5: refused' '$W/out' && ! grep -q 'holds 21.3.5' '$W/out'" "TAG1 v2: a tag on an older commit that verifies by signature is refused when its commit holds another version (rc=$rc)"
S3=$(side 21.3.3 "$V2"); M3=$(side 21.3.3 "$M5"); G update-ref refs/heads/master "$M3"
G update-ref refs/heads/stable "$S3"; mktag 21.3.3 21.3.3 "$S3" commit
rc=$(rc_of vt 21.3.3); check "[[ $rc -ne 0 ]] && grep -q 'does not contain' '$W/out' && grep -q 'to 21.3.3 on master' '$W/out'" "TAG1 v2: a tag on a commit that holds its version but not the change of .tools/repo-release to it is refused (rc=$rc)"
G update-ref refs/heads/stable "$M3"; mktag 21.3.3 21.3.3 "$M3" commit
rc=$(rc_of vt 21.3.3); check "[[ $rc -eq 0 ]] && grep -q 'holds 21.3.3 in .tools/repo-release' '$W/out' && grep -q 'contains the 1 change(s)' '$W/out'" "TAG1 v2: a commit that holds its version and contains its changes and release commits is accepted (rc=$rc)"
# Q2: stable moves on: verify-tag still accepts the correct tag (the stable tip is not a verify-tag check)
M6=$(side 21.3.31 "$M3"); G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
mktag 21.3.2 21.3.2 "$V2" commit
rc=$(rc_of vt 21.3.2); check "[[ $rc -eq 0 ]] && grep -q 'holds 21.3.2 in .tools/repo-release' '$W/out'" "TAG1 v2: verify-tag accepts the correct tag 21.3.2 after stable and master moved on (rc=$rc)"
S9=$(side 21.3.9 "$V2"); G update-ref refs/heads/stable "$S9"; mktag 21.3.9 21.3.9 "$S9" commit
rc=$(rc_of vt 21.3.9); check "[[ $rc -ne 0 ]] && grep -q 'has no change of .tools/repo-release to 21.3.9 (0)' '$W/out'" "TAG1 v2: a version that no change of master sets is refused (rc=$rc)"
G update-ref refs/heads/stable "$M6"

# tag-stable: the signed tag on the tip of stable, the merge just made, under the checks of verify-tag and the stable checks before the tag
with_fake_signer_on() { SXHELM_SIGN=enabled; releaseSigningFingerprint() { echo "$PIN"; }; with_fake_signer "$@"; }
tagstable() { TMPDIR="$W/tmp" run with_fake_signer_on routerTagStable "$@"; }
G config gpg.program "$W/fake-sign"
: > "$W/push.log"
rc=$(rc_of tagstable 21.3.31); check "[[ $rc -eq 0 ]] && [[ \"\$(G rev-parse '21.3.31^{commit}')\" == '$M6' ]] && grep -q 'made on $M6, the tip of stable' '$W/out' && [[ ! -s '$W/push.log' ]]" "TAG1 tag-stable: the signed tag is made on the tip of stable, and nothing is pushed (rc=$rc)"
rc=$(rc_of vt 21.3.31); check "[[ $rc -eq 0 ]]" "TAG1 tag-stable: the tag it made is accepted by verify-tag (rc=$rc)"
rc=$(rc_of tagstable 21.3.31); check "[[ $rc -ne 0 && \"\$(G rev-parse '21.3.31^{commit}')\" == '$M6' ]] && grep -q 'exists here already' '$W/out'" "TAG1 tag-stable: an existing tag is never replaced (rc=$rc)"
# stable is not the merge just made: its tip has the tree of master, but no second parent is master
NOMERGE=$(G commit-tree "$(G rev-parse "$M6^{tree}")" -p "$V2" -m "[chart/demo] x → 21.3.32 : no merge"); G update-ref refs/heads/stable "$NOMERGE"; G update-ref refs/heads/master "$M6"
rc=$(rc_of tagstable 21.3.32); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.32)\" ]] && grep -q 'is not the merge of master just made' '$W/out'" "TAG1 tag-stable: a stable tip with the tree of master that is not a merge of it makes no tag (rc=$rc)"
# stable is a merge of master, but its tree is not the tree of master
BADMERGE=$(G commit-tree "$(G rev-parse "$M3^{tree}")" -p "$M3" -p "$M6" -m "merge with another tree"); G update-ref refs/heads/stable "$BADMERGE"; G update-ref refs/heads/master "$M6"
rc=$(rc_of tagstable 21.3.32); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.32)\" ]] && grep -q 'does not carry the tree of master' '$W/out'" "TAG1 tag-stable: a merge of master with another tree makes no tag (rc=$rc)"
G update-ref refs/heads/stable "$M6"
M7=$(side 21.3.33 "$M6"); G update-ref refs/heads/master "$M7"; G update-ref refs/heads/stable "$M7"
rc=$(FAKE_GPGV_MODE=bad rc_of tagstable 21.3.33); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.33)\" ]] && grep -q 'was removed' '$W/out'" "TAG1 tag-stable: a tag that fails its signature check is removed, own and unpushed (rc=$rc)"
rc=$(RELEASE_UNSIGNED_TAG=yes rc_of tagstable 21.3.33); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.33)\" ]] && grep -q 'makes only a signed tag' '$W/out'" "TAG1 tag-stable: an unsigned tag is refused, nothing is made (rc=$rc)"
rc=$(TMPDIR="$W/tmp" rc_of run routerTagStable 21.3.33); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.33)\" ]] && grep -q 'SXHELM_SIGN is not enabled' '$W/out'" "TAG1 tag-stable: SXHELM_SIGN must be enabled in .tools/config, nothing is made (rc=$rc)"
G remote set-url origin "$W/does-not-exist"
rc=$(rc_of tagstable 21.3.33); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.33)\" ]] && grep -q 'cannot read the tags of origin: NOT VERIFIED' '$W/out'" "TAG1 tag-stable: a remote that cannot be read stops before the tag is made (rc=$rc)"
G remote set-url origin "$W/remote-origin"
M34=$(side 21.3.34 "$M7"); G update-ref refs/heads/master "$M34"; G update-ref refs/heads/stable "$M34"
G tag -a -m x 21.3.34 "$M34"; "$REALGIT" -C "$W/repo" push -q "$W/remote-origin" refs/tags/21.3.34 2>/dev/null; G tag -d 21.3.34 >/dev/null
rc=$(rc_of tagstable 21.3.34); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.34)\" ]] && grep -q 'origin already has the tag 21.3.34' '$W/out'" "TAG1 tag-stable: a tag that origin already has is never made again (rc=$rc)"
M35=$(side 21.3.35 "$M34"); G update-ref refs/heads/master "$M35"; G update-ref refs/heads/stable "$M35"
sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$OTHER\"/" "$W/repo/.tools/config"
rc=$(rc_of tagstable 21.3.35); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.35)\" ]] && grep -q 'the pin and the keys must be the committed ones' '$W/out'" "TAG1 tag-stable: a pin that is not the committed one (.tools/config edited) makes no tag (rc=$rc)"
G checkout -q -- .tools/config
M36=$(side 21.3.36 "$M35"); G update-ref refs/heads/master "$M36"; G update-ref refs/heads/stable "$M36"
rc=$(rc_of tagstable 21.3.36); check "[[ $rc -eq 0 ]]" "TAG1 tag-stable: after the failed tries the tag is made once the checks pass (rc=$rc)"
G config --unset gpg.program
# the chart release commit of the version that the tag does not contain: refused by (ii) alone
Y=$(side 21.3.3 "$M3"); G update-ref refs/heads/master "$Y"
T=$(G commit-tree "$(G rev-parse "$M3^{tree}")" -p "$M3" -m "[chart/demo] x → 21.3.3 : another commit on the same change"); G update-ref refs/heads/stable "$T"; mktag 21.3.3 21.3.3 "$T" commit
rc=$(rc_of vt 21.3.3); check "[[ $rc -ne 0 ]] && grep -q 'does not contain' '$W/out' && grep -q 'the chart release commit of 21.3.3' '$W/out'" "TAG1 v2: a tag that does not contain a chart release commit of its version is refused (rc=$rc)"
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"; G update-ref -d refs/tags/21.3.31 >/dev/null 2>&1; G update-ref -d refs/tags/21.3.33 >/dev/null 2>&1

# 9c. TAG1 v3: the walks name refs/heads/master (a tag or a ref named master does not redirect them), a shallow repository is refused, the tag must be an
# ancestor of stable, a set that is empty on one side is refused, and an open batch stops tag-stable
G update-ref refs/heads/stable "$M6"; G update-ref refs/heads/master "$M6"
X=$(side 21.3.40 "$V2"); Z=$(G commit-tree "$(G rev-parse "$M6^{tree}")" -p "$M6" -p "$X" -m "merge a side commit into stable"); G update-ref refs/heads/stable "$Z"
mktag 21.3.40 21.3.40 "$X" commit
rc=$(rc_of vt 21.3.40); check "[[ $rc -ne 0 ]] && grep -q 'has no change of .tools/repo-release to 21.3.40 (0)' '$W/out'" "TAG1 v3: a side commit that holds the version, reachable from stable only, is refused (rc=$rc)"
G tag master "$X"
rc=$(rc_of vt 21.3.40); check "[[ $rc -ne 0 ]] && grep -q 'has no change of .tools/repo-release to 21.3.40 (0)' '$W/out'" "TAG1 v3 (MF1): with refs/tags/master on that commit, verify-tag still refuses (rc=$rc)"
G tag -d master >/dev/null; G update-ref refs/master "$X"
rc=$(rc_of vt 21.3.40); check "[[ $rc -ne 0 ]] && grep -q 'has no change of .tools/repo-release to 21.3.40 (0)' '$W/out'" "TAG1 v3 (MF1): with refs/master on that commit, verify-tag still refuses (rc=$rc)"
G update-ref -d refs/master
mktag 21.3.2 21.3.2 "$V2" commit
rc=$(rc_of vt 21.3.2); check "[[ $rc -eq 0 ]]" "TAG1 v3: the baseline, the tag of 21.3.2 on its commit, is accepted (rc=$rc)"
echo "$(G rev-parse HEAD)" > "$W/repo/.git/shallow"
rc=$(rc_of vt 21.3.2); check "[[ $rc -ne 0 ]] && grep -q 'this is a shallow repository' '$W/out'" "TAG1 v3: a shallow repository is refused, the same tag passes without it (rc=$rc)"
rm -f "$W/repo/.git/shallow"
G update-ref refs/heads/stable "$V2"
mktag 21.3.3 21.3.3 "$M3" commit
rc=$(rc_of vt 21.3.3); check "[[ $rc -ne 0 ]] && grep -q 'is not an ancestor of stable' '$W/out'" "TAG1 v3: a tag on a commit that stable does not contain is refused (rc=$rc)"
G update-ref refs/heads/stable "$Z"
D=$(side 21.3.41 "$M6" "[docs] set the version"); G update-ref refs/heads/master "$D"
T4=$(side 21.3.41 "$D" "[docs] the same change, later"); G update-ref refs/heads/stable "$T4"
mktag 21.3.41 21.3.41 "$T4" commit
rc=$(rc_of vt 21.3.41); check "[[ $rc -ne 0 ]] && grep -q 'to 21.3.41 (1) or no chart release commit of 21.3.41 (0)' '$W/out'" "TAG1 v3 (T04): a change of master without a chart release commit is refused (rc=$rc)"
C5=$(side 21.1.1 "$M6" "[chart/demo] x → 21.3.42 : test release"); G update-ref refs/heads/master "$C5"
T5=$(side 21.3.42 "$C5"); G update-ref refs/heads/stable "$T5"
mktag 21.3.42 21.3.42 "$T5" commit
rc=$(rc_of vt 21.3.42); check "[[ $rc -ne 0 ]] && grep -q 'to 21.3.42 (0) or no chart release commit of 21.3.42 (1)' '$W/out'" "TAG1 v3 (T05): a chart release commit without a change of repo-release is refused (rc=$rc)"
Cx=$(side 21.3.43 "$M6"); D2=$(side 21.3.43 "$M6" "[docs] set 21.3.43 too")
M2=$(G commit-tree "$(G rev-parse "$Cx^{tree}")" -p "$D2" -p "$Cx" -m "merge"); G update-ref refs/heads/master "$M2"
T2=$(side 21.3.43 "$Cx"); G update-ref refs/heads/stable "$T2"
mktag 21.3.43 21.3.43 "$T2" commit
rc=$(rc_of vt 21.3.43); check "[[ $rc -ne 0 ]] && grep -q 'does not contain' '$W/out' && grep -q 'the change of .tools/repo-release to 21.3.43' '$W/out'" "TAG1 v3 (T02): a change of master with a non-chart subject, not contained in the tag, refuses it (rc=$rc)"
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
: > "$W/repo/.tools/release-batch"; G add -f -- .tools/release-batch; G commit -q -m "an open batch"
rc=$(rc_of tagstable 21.3.44); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.44)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 tag-stable: an open batch (.tools/release-batch) stops it, nothing is made (rc=$rc)"
G rm -q -- .tools/release-batch; G commit -q -m "no open batch"

# 9d. TAG1 v3 (S7): a commit of master whose .tools/repo-release cannot be read refuses the tag; it is never skipped as "not a change". The blob that only Cw
# holds (its content has a newline, the others have none: the same text, another blob) is deleted from the object store.
sidenl() { local idx=$W/side.idx blob tree; rm -f "$idx"; GIT_INDEX_FILE=$idx G read-tree "$2" && blob=$(printf '%s' "$1" | G hash-object -w --stdin) && GIT_INDEX_FILE=$idx G update-index --add --cacheinfo "100644,$blob,.tools/repo-release" && tree=$(GIT_INDEX_FILE=$idx G write-tree) && rm -f "$idx" && G commit-tree "$tree" -p "$2" -m "${3:-[chart/demo] x → $1 : test release}"; }
G update-ref refs/heads/stable "$M6"; G update-ref refs/heads/master "$M6"
Cz=$(sidenl 21.3.45 "$M6" "[chart/demo] x → 21.3.45 : test release")
Dw=$(sidenl 21.3.45 "$Cz" "[docs] the same version")
Cw=$(side 21.3.45 "$M6" "[docs] a change whose blob is deleted")
Mg=$(G commit-tree "$(G rev-parse "$Dw^{tree}")" -p "$Cw" -p "$Dw" -m "merge")
G update-ref refs/heads/master "$Mg"
T7=$(sidenl 21.3.45 "$Dw" "[chart/demo] x → 21.3.45 : test release"); G update-ref refs/heads/stable "$T7"
CWB=$(printf '21.3.45\n' | G hash-object --stdin); rm -f "$W/repo/.git/objects/${CWB:0:2}/${CWB:2}"
mktag 21.3.45 21.3.45 "$T7" commit
rc=$(rc_of vt 21.3.45); check "[[ $rc -ne 0 ]] && grep -q 'cannot read .tools/repo-release of' '$W/out'" "TAG1 v3 (S7): an unreadable .tools/repo-release of a commit of master refuses the tag (rc=$rc)"
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"

# 9e. TAG1 FU (V02, V05): the chart release walk and the stable ancestor check name refs/heads, never a bare name that a tag or a ref can take
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
D46=$(side 21.3.46 "$M6" "[docs] set the version"); G update-ref refs/heads/master "$D46"
C46=$(side 21.3.46 "$D46"); G update-ref refs/heads/master "$C46"
T46=$(side 21.3.46 "$D46" "[chart/demo] x → 21.3.46 : the tagged copy"); G update-ref refs/heads/stable "$T46"
G tag master "$T46"
mktag 21.3.46 21.3.46 "$T46" commit
rc=$(rc_of vt 21.3.46); check "[[ $rc -ne 0 ]] && grep -q 'the chart release commit of 21.3.46' '$W/out'" "TAG1 FU (V02): a tag named master does not redirect the chart release walk, which refuses a commit of master that the tagged commit does not contain (rc=$rc)"
G tag -d master >/dev/null
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
T47=$(side 21.3.47 "$M6" "[chart/demo] x → 21.3.47 : test release"); G update-ref refs/heads/master "$T47"; G update-ref refs/heads/stable "$M6"
X47=$(side 21.3.48 "$T47" "[docs] a descendant of the tagged commit"); G tag stable "$X47"
mktag 21.3.47 21.3.47 "$T47" commit
rc=$(rc_of vt 21.3.47); check "[[ $rc -ne 0 ]] && grep -q 'which is not an ancestor of stable' '$W/out'" "TAG1 FU (V05): a tag named stable does not make the tagged commit an ancestor of the stable branch (rc=$rc)"
G tag -d stable >/dev/null
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"

# 9f. TAG1 FU-2: the unpublished refusal (V06), the replace objects (V18), the subject form (V19), the two belongs checks around the signature (V20, V21),
# and the open batch read from HEAD like the release paths do (FU-5)
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
# V06: a chart changed since the last tag, with a release that no served index has: tag-stable refuses before it makes anything
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$W/repo/charts/demo/Chart.yaml"; G commit -q -am "[chart/demo] 21.3.1 → 21.3.2 : a release that no index serves"
rc=$(rc_of tagstable 21.3.50); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.50)\" ]] && grep -q 'a chart is released and not published' '$W/out'" "TAG1 FU (V06): tag-stable refuses while a chart is released and not published, nothing is made (rc=$rc)"
G reset -q --hard HEAD~1
# V18: a replace ref on the stable tip does not change what tag-stable reads (S2): the merge check sees the real parents
X18=$(side 21.3.31 "$M6" "[docs] a side commit"); Z18=$(G commit-tree "$(G rev-parse "$M6^{tree}")" -p "$M6" -p "$X18" -m "merge a side commit into stable"); G update-ref refs/heads/stable "$Z18"
R18=$(G commit-tree "$(G rev-parse "$M6^{tree}")" -p "$X18" -p "$M6" -m "the replacement"); G replace -f "$Z18" "$R18"
rc=$(rc_of tagstable 21.3.31); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.31)\" ]] && grep -q 'is not the merge of master just made' '$W/out'" "TAG1 FU (V18): a replace ref on the stable tip does not make its merge of master (S2) (rc=$rc)"
G replace -d "$Z18" >/dev/null; G update-ref refs/heads/stable "$M6"
# V19: a subject that names the version without the chart release form is not a chart release commit
C49=$(side 21.3.49 "$M6" "[chart/demo] x → 21.3.49 : test release"); E49=$(side 21.3.49 "$C49" "[docs] mention → 21.3.49 : not a release"); G update-ref refs/heads/master "$E49"
T49=$(side 21.3.49 "$C49" "[chart/demo] x → 21.3.49 : the tagged copy"); G update-ref refs/heads/stable "$T49"
mktag 21.3.49 21.3.49 "$T49" commit
rc=$(rc_of vt 21.3.49); check "[[ $rc -eq 0 ]]" "TAG1 FU (V19): a subject without the chart release form does not count as a chart release commit (rc=$rc)"
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
# V20 and V21: the belongs check before the signature, and the removal after the one that follows the signature. A wrapper fails call number k
with_belongs_fail_at() { local k=$1; shift; eval "$(declare -f releaseTagBelongs | sed '1s/.*/orig_rtb ()/')"; releaseTagBelongs() { TB_N=$(( ${TB_N:-0} + 1 )); if (( TB_N == k )); then echo "forced failure of releaseTagBelongs call $k" >&2; return 1; fi; orig_rtb "$@"; }; with_fake_signer_on "$@"; }
tagstable_fail_at() { TMPDIR="$W/tmp" run with_belongs_fail_at "$@"; }
M52=$(side 21.3.52 "$M6" "[chart/demo] x → 21.3.52 : test release"); G update-ref refs/heads/master "$M52"; G update-ref refs/heads/stable "$M52"
G config gpg.program "$W/fake-sign"
rc=$(rc_of tagstable_fail_at 1 routerTagStable 21.3.52); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.52)\" ]] && grep -q 'forced failure of releaseTagBelongs call 1' '$W/out' && ! grep -q 'was removed' '$W/out'" "TAG1 FU (V21): a tag whose check before the signature fails is never made (rc=$rc)"
M53=$(side 21.3.53 "$M52" "[chart/demo] x → 21.3.53 : test release"); G update-ref refs/heads/master "$M53"; G update-ref refs/heads/stable "$M53"
rc=$(rc_of tagstable_fail_at 2 routerTagStable 21.3.53); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.53)\" ]] && grep -q 'forced failure of releaseTagBelongs call 2' '$W/out' && grep -q 'was removed' '$W/out'" "TAG1 FU (V20): a tag that fails the check after its signature is removed, own and unpushed (rc=$rc)"
G config --unset gpg.program
G update-ref refs/heads/master "$M6"; G update-ref refs/heads/stable "$M6"
# FU-5 (v2, MF1 of the review of v1): the open batch refuses when it is listed at HEAD, present in the work tree, or staged. A batch that is untracked refuses,
# a batch committed and then deleted from the work tree refuses, a batch that is only staged refuses, and a committed batch whose blob is missing refuses
: > "$W/repo/.tools/release-batch"
rc=$(rc_of tagstable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 FU (FU-5): an untracked .tools/release-batch in the work tree refuses tag-stable, nothing is made (rc=$rc)"
rm -f "$W/repo/.tools/release-batch"
: > "$W/repo/.tools/release-batch"; G add -f -- .tools/release-batch; rm -f "$W/repo/.tools/release-batch"
rc=$(rc_of tagstable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 FU (FU-5): a .tools/release-batch that is only staged refuses tag-stable, nothing is made (rc=$rc)"
G rm -q --cached -- .tools/release-batch >/dev/null 2>&1; rm -f "$W/repo/.tools/release-batch"
: > "$W/repo/.tools/release-batch"; G add -f -- .tools/release-batch; G commit -q -m "an open batch, still in the work tree"
rc=$(rc_of tagstable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 FU (FU-5): a committed .tools/release-batch that is still in the work tree refuses tag-stable (rc=$rc)"
G rm -q -- .tools/release-batch; G commit -q -m "no open batch"
: > "$W/repo/.tools/release-batch"; G add -f -- .tools/release-batch; G commit -q -m "an open batch"; rm -f "$W/repo/.tools/release-batch"
rc=$(rc_of tagstable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 FU (FU-5): a committed .tools/release-batch deleted from the work tree still refuses tag-stable (rc=$rc)"
G rm -q -- .tools/release-batch; G commit -q -m "no open batch"
with_ls_tree_fail() { git() { if [[ "$*" == *"ls-tree"*"release-batch"* ]]; then return 128; fi; command git "$@"; }; with_fake_signer_on "$@"; }
rc=$(TMPDIR="$W/tmp" rc_of run with_ls_tree_fail routerTagStable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'cannot read HEAD: nothing is made' '$W/out'" "TAG1 FU (FU-5): an ls-tree of HEAD that fails refuses tag-stable with its own message, nothing is made (rc=$rc)"
: > "$W/repo/.tools/release-batch"; G add -f -- .tools/release-batch; G commit -q -m "an open batch with a blob to lose"; rm -f "$W/repo/.tools/release-batch"
BB=$(G rev-parse "HEAD:.tools/release-batch"); rm -f "$W/repo/.git/objects/${BB:0:2}/${BB:2}"
rc=$(rc_of tagstable 21.3.54); check "[[ $rc -ne 0 && -z \"\$(G tag -l 21.3.54)\" ]] && grep -q 'an open batch' '$W/out'" "TAG1 FU (FU-5): a committed .tools/release-batch whose blob is missing refuses tag-stable (rc=$rc)"

# 10. nothing is left or written
check "[[ -z \"\$(ls -A '$W/tmp')\" ]]" "no temporary keyring directory is left in TMPDIR"
check "[[ ! -e '$PWN' ]]" "no program of the git config ran"
check "! grep -v '^ *#' '$ROOT/.tools/cli' | grepq 'tag -v\\|verify-tag --raw'" "the cli no longer runs git tag -v or git verify-tag"
check "! grep -v '^ *#' '$ROOT/.tools/cli' | grep 'gpgv ' | grep -v 'releaseGpgv\\|/usr/bin/gpgv' | grepq ." "gpgv is called through releaseGpgv, by its absolute path"
check "! pgrep -af 'gpg-agent|dirmngr|keyboxd' | grep -F -q '$W'" "no gpg agent serves the temporary directories"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
