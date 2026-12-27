#!/usr/bin/env bash
# Tests (the REAL gpgv on a REAL signed provenance file, no stub; the public key of docs/pgp_keys.asc, no secret key, a fake bucket, no network) of the trust put in a provenance
# file by make publish and make sync-push: the file is exactly one clearsigned message, signed by the pinned key, and the sha256 of the package is read ONLY from the text gpgv
# says is signed, under one `files:` entry, for the name of the package. The fixture is the PUBLIC .tgz and .tgz.prov of the served cluster-argocd 21.3.502
# (tests/release/fixtures). The attacks are the ones of the review of 2026-12-18: a forged `files:` block before the header (gpgv still answers "good signature"), after the
# end, a second message, a package that is not the signed one, a package renamed to the name of another version. Usage: tests/release/prov-check.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_REAL_GPG=yes
export FIXTURE_S3=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
cleanup() { [[ "${GNUPGHOME:-}" == "$W"/* ]] && gpgconf --kill all >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
for c in gpg gpgv gpgconf; do command -v "$c" >/dev/null 2>&1 || { echo "FAIL $c is not installed"; exit 1; }; done
[[ -x /usr/bin/gpgv ]] || { echo "FAIL /usr/bin/gpgv is not installed"; exit 1; }
export FAKE_CURL_LOG="$W/curl.log"; : > "$FAKE_CURL_LOG"
B=$FAKE_S3_DIR/sx-helm-repository-prod
M=$W/repo/.reposync
FX=$ROOT/tests/release/fixtures
PIN=$(sed -n 's/^RELEASE_TAG_SIGNKEY="\([0-9A-F]\{40\}\)".*/\1/p' "$ROOT/.tools/config")
OTHER=0123456789ABCDEF0123456789ABCDEF01234567
NAME=cluster-argocd-21.3.502
REALSHA=$(sed -n "s/^  $NAME.tgz: sha256:\\([0-9a-f]\\{64\\}\\)\$/\\1/p" "$FX/$NAME.tgz.prov")
check "[[ \"$PIN\" =~ ^[0-9A-F]{40}\$ && \"$REALSHA\" == \"\$(sha256sum $FX/$NAME.tgz | cut -d' ' -f1)\" ]]" "the pin is read from .tools/config and the fixture package is the one its provenance file names"

mkrepo; reset_logs
cp "$ROOT/docs/pgp_keys.asc" "$W/repo/docs/pgp_keys.asc"
sed -i "s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=\"$PIN\"/" "$W/repo/.tools/config"
G add -A; G commit -q -m "pin and public keys"
mkdir -p "$W/work"; cp "$FX/$NAME.tgz" "$FX/$NAME.tgz.prov" "$W/work/"
pc() { run releasePairCheck "$1" "$2" "${3:-$PIN}"; }     # the reason, or nothing

# 1. the real pair is accepted
out=$(pc "$W/work/$NAME.tgz" "$W/work/$NAME.tgz.prov")
check "[[ -z \"$out\" ]]" "the real signed pair of a served package is accepted by the real gpgv (output: '$out')"

# 2. the attacks on the provenance file
FORGED="files:\n  $NAME.tgz: sha256:$(printf '0%.0s' $(seq 64))\n"
mkdir -p "$W/atk"
printf "$FORGED" > "$W/atk/prepended.prov"; cat "$FX/$NAME.tgz.prov" >> "$W/atk/prepended.prov"
out=$(pc "$W/work/$NAME.tgz" "$W/atk/prepended.prov")
check "grep -q 'not exactly one clearsigned message' <<<'$out'" "a forged files: block before the header (gpgv still says good signature) is refused: $out"
{ cat "$FX/$NAME.tgz.prov"; printf '\n'; printf "$FORGED"; } > "$W/atk/appended.prov"
out=$(pc "$W/work/$NAME.tgz" "$W/atk/appended.prov")
check "grep -q 'not exactly one clearsigned message' <<<'$out'" "a block after the END line is refused: $out"
{ cat "$FX/$NAME.tgz.prov"; printf '\n'; cat "$FX/$NAME.tgz.prov"; } > "$W/atk/two.prov"
out=$(pc "$W/work/$NAME.tgz" "$W/atk/two.prov")
check "grep -q 'not exactly one clearsigned message' <<<'$out'" "two signed messages in one file are refused: $out"
printf 'x\n' | cat - "$FX/$NAME.tgz.prov" > "$W/atk/one-line.prov"
out=$(pc "$W/work/$NAME.tgz" "$W/atk/one-line.prov")
check "grep -q 'not exactly one clearsigned message' <<<'$out'" "one byte line before the header is refused: $out"
sed 's/^  cluster-argocd-21.3.502.tgz: sha256:\(.\)/  cluster-argocd-21.3.502.tgz: sha256:0/' "$FX/$NAME.tgz.prov" > "$W/atk/edited.prov"
out=$(pc "$W/work/$NAME.tgz" "$W/atk/edited.prov")
check "grep -q 'no good signature of the pinned key' <<<'$out'" "a signed text that is edited breaks the signature: $out"
out=$(pc "$W/work/$NAME.tgz" "$W/work/$NAME.tgz.prov" "$OTHER")
check "grep -q 'no good signature of the pinned key' <<<'$out'" "another pinned fingerprint than the signer is refused: $out"

# 3. the package must be the signed one, under the signed name
cp "$FX/$NAME.tgz" "$W/atk/changed.tgz"; printf 'x' >> "$W/atk/changed.tgz"; mv "$W/atk/changed.tgz" "$W/atk/$NAME.tgz"
out=$(pc "$W/atk/$NAME.tgz" "$W/work/$NAME.tgz.prov")
check "grep -q 'sha256 of the package is not the one its signed provenance text names' <<<'$out'" "a package that is not the signed one is refused: $out"
cp "$FX/$NAME.tgz" "$W/atk/cluster-argocd-21.3.999.tgz"
out=$(pc "$W/atk/cluster-argocd-21.3.999.tgz" "$W/work/$NAME.tgz.prov")
check "[[ -n \"$out\" ]]" "the signed package renamed to the name of another version is refused: $out"

# 4. make publish with the real file: the pair goes out, the forged one does not and the index stays
mkdir -p "$M/21" "$M/stable"; for r in stable 21; do cp "$W/work/$NAME.tgz" "$W/work/$NAME.tgz.prov" "$M/$r/"; printf 'apiVersion: v1\nentries: {}\n' > "$M/$r/index.yaml"; done
run eval 'SXHELM_SIGN=enabled; awsS3SyncUpload "$W/repo/.reposync/stable" stable; awsS3SyncUpload "$W/repo/.reposync/21" 21' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $B/21/$NAME.tgz && -e $B/21/$NAME.tgz.prov && -e $B/21/index.yaml && -e $B/stable/$NAME.tgz ]]" "make publish with signing on creates the real signed pair in stable and in the line, and the indexes (rc=$rc)"
rm -rf "$FAKE_S3_DIR"; mkdir -p "$B"; cp "$W/work/$NAME.tgz" "$M/21/"; cp "$W/atk/prepended.prov" "$M/21/$NAME.tgz.prov"
run eval 'SXHELM_SIGN=enabled; awsS3SyncUpload "$W/repo/.reposync/21" 21' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/21/$NAME.tgz && ! -e $B/21/index.yaml ]] && grep -q 'not exactly one clearsigned message' '$W/o'" "make publish with the forged provenance file creates nothing and no index (rc=$rc)"

# 5. make sync-push with the real file and with the forged one
rm -rf "$FAKE_S3_DIR" "$M"; mkdir -p "$B" "$M/stable" "$M/21"
for r in stable 21; do cp "$W/work/$NAME.tgz" "$W/work/$NAME.tgz.prov" "$M/$r/"; done
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval 'SXHELM_SIGN=enabled; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $B/stable/$NAME.tgz.prov && -e $B/21/$NAME.tgz.prov ]]" "make sync-push creates the four keys of the real pair (rc=$rc)"
rm -rf "$FAKE_S3_DIR" "$M"; mkdir -p "$B" "$M/stable" "$M/21"
for r in stable 21; do cp "$W/work/$NAME.tgz" "$M/$r/"; cp "$W/atk/prepended.prov" "$M/$r/$NAME.tgz.prov"; done
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval 'SXHELM_SIGN=enabled; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/$NAME.tgz && ! -e $B/21/$NAME.tgz ]] && grep -q 'not exactly one clearsigned message' '$W/o'" "make sync-push with the forged provenance file creates nothing (rc=$rc)"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
