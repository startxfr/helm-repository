#!/usr/bin/env bash
# Tests (real cli and cli-s3, a fake bucket that is a directory, fake aws, curl and helm, no network, no real key) of make sync-push and of the pair rule of make publish:
# the push creates ONLY package keys the bucket lacks (an allowlist <repo>/<chart>-<X.Y.Z>.tgz and .prov, never an index or another file), as pairs (package first), after
# the checks (signer, sha256 of the provenance file, identical copies in stable and the line, digest of the index of the mirror), prints the plan and creates nothing without the
# confirmation of the owner, and exits non-zero when anything is left out. The signer is a stub here (a real gpg cannot run in the sandbox: tests/release/package-signer.sh).
# Usage: tests/release/sync-push.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
export FAKE_CURL_LOG="$W/curl.log"; : > "$FAKE_CURL_LOG"
B=$FAKE_S3_DIR/sx-helm-repository-prod
M=$W/repo/.reposync
# the signer is a stub (the real gpgv on a real signed .prov is tests/release/prov-check.sh): "forged" in the file is a bad signature, the signed text is what stands between the blank line
# after Hash: and the signature, as gpgv --output writes it
STUBS='SXHELM_SIGN=enabled; releaseSigningFingerprint() { echo AAAA; }; releasePackageVerifySigner() { grep -q forged "$1" && return 1; [[ -n "${3:-}" ]] && awk "/^-----BEGIN PGP SIGNATURE-----\$/ {exit} started {print} /^\$/ && hdr {started=1} /^Hash:/ {hdr=1}" "$1" > "$3"; return 0; }'
newrepo() { mkrepo; printf 'public keys\n' > "$W/repo/docs/pgp_keys.asc"; G add -A; G commit -q -m "the public keys"; reset_logs; rm -rf "$FAKE_S3_DIR"; mkdir -p "$B" "$M/stable" "$M/21" "$M/devel"; }
# mk <repo> <chart-version> <content>: a package and its provenance file (the sha256 it names) in the mirror
prov() { printf -- '-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA512\n\nname: %s\nversion: %s\nfiles:\n  %s.tgz: sha256:%s\n-----BEGIN PGP SIGNATURE-----\n\nc2ln\n-----END PGP SIGNATURE-----\n' "${2%-*}" "${2##*-}" "$2" "$3" > "$1"; }
mk() { mkdir -p "$M/$1"; printf '%s' "$3" > "$M/$1/$2.tgz"; prov "$M/$1/$2.tgz.prov" "$2" "$(sha256sum "$M/$1/$2.tgz" | cut -d' ' -f1)"; }
bucketcopy() { mkdir -p "$(dirname "$B/$1")"; cp -- "$2" "$B/$1"; openssl dgst -sha256 -binary "$B/$1" | base64 -w0 > "$B/$1.sha256"; }
pair() { mk stable "$1" "$2"; mk 21 "$1" "$2"; }
puts() { grep -c 'put-object' "$W/aws.log"; }
baseu() { ( source "$W/repo/.tools/config"; echo "$HELM_REPO_BASEURL" ); }
shaof() { sha256sum "$1" | cut -d' ' -f1; }
# gen_index <repo> <chart> <version>...: the index that helm writes for these packages of the mirror repository (digests, urls)
gen_index() {
  local repo=$1 chart=$2 v; shift 2
  echo 'apiVersion: v1'; echo 'entries:'; echo "  $chart:"
  for v in "$@"; do
    echo "  - version: $v"; echo "    digest: $(shaof "$M/$repo/$chart-$v.tgz")"; echo "    urls: [$(baseu)/$repo/$chart-$v.tgz]"
  done
}
bucketput() { mkdir -p "$(dirname "$B/$1")"; printf '%s' "$2" > "$B/$1"; openssl dgst -sha256 -binary "$B/$1" | base64 -w0 > "$B/$1.sha256"; }
push() { RELEASE_CONFIRM_S3_PUSH=${CONFIRM:-yes} INTERACTIVE=false run eval "$STUBS"'; routerSyncToS3' > "$W/o" 2>&1; rc=$?; }

# 1. a pair in stable and the line, confirmed: four keys, stable before the line, the package before its provenance file
newrepo; pair demo-21.3.2 "bytes of the package"
push
check "[[ $rc -eq 0 ]] && [[ -e $B/stable/demo-21.3.2.tgz && -e $B/stable/demo-21.3.2.tgz.prov && -e $B/21/demo-21.3.2.tgz && -e $B/21/demo-21.3.2.tgz.prov ]]" "a signed pair in stable and in the line is created, four keys (rc=$rc)"
check "[[ \$(grep 'put-object' '$W/aws.log' | sed -E 's/.*--key ([^ ]+).*/\\1/' | tr '\\n' ' ') == 'stable/demo-21.3.2.tgz stable/demo-21.3.2.tgz.prov 21/demo-21.3.2.tgz 21/demo-21.3.2.tgz.prov ' ]]" "the order is stable package, stable provenance file, line package, line provenance file"

# 2. without the confirmation of the owner: the plan is printed and nothing is created
newrepo; pair demo-21.3.2 "bytes"
CONFIRM=no push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'create stable/demo-21.3.2.tgz' '$W/o' && grep -q 'nothing was created' '$W/o' && [[ ! -e $B/stable/demo-21.3.2.tgz ]]" "without RELEASE_CONFIRM_S3_PUSH=yes the plan is printed, nothing is created and the exit status is non-zero while keys remain (rc=$rc)"
# interactive: the number of keys is typed
newrepo; pair demo-21.3.2 "bytes"
printf '3\n' | RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=true run eval "$STUBS"'; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'not confirmed' '$W/o'" "a wrong confirmation typed creates nothing (rc=$rc)"

# 3. the allowlist: an index, another file, an odd key are left out and counted (rc != 0), the good pair is still created
newrepo; pair demo-21.3.2 "bytes"; printf 'apiVersion: v1\nentries: {}\n' > "$M/stable/index.yaml"; printf 'x' > "$M/stable/notes.txt"; printf 'x' > "$M/stable/demo-21.3.2.tgz.sig"; mkdir -p "$M/noschema"; printf 'x' > "$M/noschema/demo-21.3.2.tgz"
push
check "[[ $rc -ne 0 && -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/index.yaml && ! -e $B/stable/notes.txt && ! -e $B/stable/demo-21.3.2.tgz.sig && ! -e $B/noschema/demo-21.3.2.tgz ]] && [[ \$(grep -c '    left ' '$W/o') -eq 4 ]]" "an index, another file, an odd key and a repository that is not allowed are left out and counted, the good pair is created (rc=$rc)"

# a complete signed pair in a repository that is not allowed (frozen or unknown) is left out, key by key
newrepo; mk noschema demo-21.3.2 "a"; mk "unknown" demo-21.3.2 "a"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'left   noschema/demo-21.3.2.tgz: not an allowed package key' '$W/o' && grep -q 'left   unknown/demo-21.3.2.tgz.prov: not an allowed package key' '$W/o'" "a signed pair in noschema or in an unknown repository is not pushed (rc=$rc)"

# the allowlist: no leading zero in the version, a symbolic link, a line that is not configured
newrepo; mk stable demo-01.2.3 "a"; mk 21 demo-01.2.3 "a"; mk 20 demo-20.1.1 "a"; mk stable demo-20.1.1 "a"; mk 15 demo-15.1.1 "a"; ln -s /etc/hostname "$M/stable/demo-21.3.9.tgz"
push
check "[[ \$(puts) -eq 4 ]] && [[ -e $B/20/demo-20.1.1.tgz && -e $B/stable/demo-20.1.1.tgz ]] && [[ ! -e $B/stable/demo-01.2.3.tgz && ! -e $B/15/demo-15.1.1.tgz ]] && grep -q 'left   stable/demo-21.3.9.tgz: a symbolic link' '$W/o' && grep -q 'left   stable/demo-01.2.3.tgz: not an allowed' '$W/o' && grep -q 'left   15/demo-15.1.1.tgz: not an allowed' '$W/o'" "a version with a leading zero, a symbolic link and a line that is not configured are left out; a configured line (20) is pushed (rc=$rc)"

# the files the mirror holds on purpose are ignored (not counted); another stray file still counts
newrepo; pair demo-21.3.2 "bytes"; : > "$M/.dummy"; printf 'x' > "$M/stable/artifacthub-repo.yml"; printf 'x' > "$M/21/artifacthub-repo.yml"
push
check "[[ $rc -eq 0 && \$(puts) -eq 4 ]] && grep -q 'ignored, never uploaded: .dummy' '$W/o' && grep -q 'ignored, never uploaded: stable/artifacthub-repo.yml' '$W/o' && ! grep -q '    left ' '$W/o'" "the files of the mirror that are never uploaded (.dummy, artifacthub-repo.yml of a repository) are ignored and not counted: rc 0 (rc=$rc)"
newrepo; pair demo-21.3.2 "bytes"; printf 'x' > "$M/cleanup_history.py"; printf 'x' > "$M/stable/artifacthub-repo.yml.bak"
push
check "[[ $rc -ne 0 ]] && grep -q 'left   cleanup_history.py: not an allowed' '$W/o' && grep -q 'left   stable/artifacthub-repo.yml.bak: not an allowed' '$W/o'" "a script or another stray file of the mirror is not on the exact ignore list: it is left out and counted (rc=$rc)"
# the config must be the committed one
newrepo; pair demo-21.3.2 "bytes"; echo "# changed" >> "$W/repo/.tools/config"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'differs from HEAD' '$W/o'" "sync-push refuses a .tools/config that is not the committed one (rc=$rc)"
# the signed text holds exactly one files: entry
newrepo; pair demo-21.3.2 "bytes"
for r in stable 21; do sed -i 's#^  demo-21.3.2.tgz: sha256:\(.*\)$#  demo-21.3.2.tgz: sha256:\1\n  other-1.0.0.tgz: sha256:\1#' "$M/$r/demo-21.3.2.tgz.prov"; done
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'exactly one files: entry' '$W/o'" "a signed text with two files: entries is refused (rc=$rc)"
# the pair that is uploaded is the private copy that was checked: a file that changes after the check does not go out
newrepo; pair demo-21.3.2 "bytes of the package"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS"'; orig_pair_check="$(declare -f releasePairCheck)"; releasePairCheck() { printf tampered > "$W/repo/.reposync/stable/demo-21.3.2.tgz"; printf tampered > "$W/repo/.reposync/21/demo-21.3.2.tgz"; return 0; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ \"\$(cat $B/stable/demo-21.3.2.tgz 2>/dev/null)\" != tampered && \"\$(cat $B/21/demo-21.3.2.tgz 2>/dev/null)\" != tampered ]] && [[ \"\$(cat $B/stable/demo-21.3.2.tgz)\" == 'bytes of the package' ]]" "a file of the mirror that changes after the check does not go out: the uploaded bytes are the checked copy (rc=$rc)"

# 4. a pair or nothing
newrepo; mk stable demo-21.3.2 "a"; mk 21 demo-21.3.2 "a"; rm "$M/stable/demo-21.3.2.tgz.prov"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'go together or not at all' '$W/o'" "a package without its provenance file is left out, and so is its copy (rc=$rc)"
newrepo; pair demo-21.3.2 "a"; bucketput stable/demo-21.3.2.tgz.prov "x"
push
check "[[ $rc -ne 0 && ! -e $B/stable/demo-21.3.2.tgz ]] && grep -q 'go together or not at all' '$W/o'" "a package whose provenance file is already on the bucket (a half pair) is left out"

# 5. the checks
newrepo; pair demo-21.3.2 "a"; sed -i 's/^c2ln/forged/' "$M/stable/demo-21.3.2.tgz.prov" "$M/21/demo-21.3.2.tgz.prov"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'no good signature of the pinned key' '$W/o'" "a provenance file that the pinned key did not sign is left out (rc=$rc)"
newrepo; pair demo-21.3.2 "a"; prov "$M/stable/demo-21.3.2.tgz.prov" demo-21.3.2 "$(printf 'z' | sha256sum | cut -d' ' -f1)"; cp "$M/stable/demo-21.3.2.tgz.prov" "$M/21/demo-21.3.2.tgz.prov"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'sha256 of the package is not the one its signed provenance text names' '$W/o'" "a package whose sha256 is not the one of its provenance file is left out"
newrepo; pair demo-21.3.2 "a"; printf 'b' > "$M/21/demo-21.3.2.tgz"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'copy in .* is missing or has other bytes' '$W/o'" "stable and the line copies with other bytes: both left out"
newrepo; mk stable demo-21.3.2 "a"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'copy in 21 is missing' '$W/o'" "a stable pair without its line copy is left out"
newrepo; pair demo-21.3.2 "a"; mkdir -p "$W/repo/docs/repos/stable"; printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.3.2\n    digest: deadbeef\n    urls: [x]\n' > "$W/repo/docs/repos/stable/index.yaml"; G add -A; G commit -q -m idx
push
check "[[ $rc -ne 0 ]] && grep -q 'digest of the package is not the one of its entry in the committed index of stable' '$W/o' && ! [[ -e $B/stable/demo-21.3.2.tgz ]]" "a package whose digest differs from its entry in the index of the mirror is left out; the index itself is never pushed"
newrepo; pair demo-21.3.2 "a"; mkdir -p "$W/repo/docs/repos/stable"; printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.3.2\n    digest: %s\n    urls: [x]\n' "$(sha256sum "$M/stable/demo-21.3.2.tgz" | cut -d' ' -f1)" > "$W/repo/docs/repos/stable/index.yaml"; G add -A; G commit -q -m idx
push
check "[[ -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/index.yaml ]]" "the digest of the index entry equal to the package: pushed (the index stays out: rc=$rc)"

# 6. what the bucket already has is not touched and not reported; the line copy of a stable pair that is already there can be completed
newrepo; pair demo-21.3.2 "a"; bucketcopy stable/demo-21.3.2.tgz "$M/stable/demo-21.3.2.tgz"; bucketcopy stable/demo-21.3.2.tgz.prov "$M/stable/demo-21.3.2.tgz.prov"
push
check "[[ $rc -eq 0 && -e $B/21/demo-21.3.2.tgz && -e $B/21/demo-21.3.2.tgz.prov ]] && ! grep -q 'put-object.*--key stable' '$W/aws.log'" "keys the bucket has are skipped, the missing line pair is created (rc=$rc)"

# 6b. one copy of the pair is already on the bucket with other bytes: the other copy is never created (the divergence of the first release of the line), in both directions
newrepo; pair demo-21.3.2 "mirror bytes B"; bucketput stable/demo-21.3.2.tgz "bucket bytes A"; bucketput stable/demo-21.3.2.tgz.prov "prov of A"
push
check "[[ $rc -ne 0 && ! -e $B/21/demo-21.3.2.tgz && ! -e $B/21/demo-21.3.2.tgz.prov && \$(puts) -eq 0 ]] && grep -q 'that is already on the bucket has other bytes' '$W/o'" "stable served with other bytes, the line copy missing: the line copy is not created (rc=$rc)"
newrepo; pair demo-21.3.2 "mirror bytes B"; bucketput 21/demo-21.3.2.tgz "bucket bytes A"; bucketput 21/demo-21.3.2.tgz.prov "prov of A"
push
check "[[ $rc -ne 0 && ! -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/demo-21.3.2.tgz.prov && \$(puts) -eq 0 ]] && grep -q 'that is already on the bucket has other bytes' '$W/o'" "the line served with other bytes, the stable copy missing: the stable copy is not created (rc=$rc)"
newrepo; pair demo-21.3.2 "same bytes"; bucketcopy 21/demo-21.3.2.tgz "$M/21/demo-21.3.2.tgz"; bucketcopy 21/demo-21.3.2.tgz.prov "$M/21/demo-21.3.2.tgz.prov"
push
check "[[ $rc -eq 0 && -e $B/stable/demo-21.3.2.tgz && -e $B/stable/demo-21.3.2.tgz.prov ]]" "the line served with the same bytes: the stable copy is created (rc=$rc)"
newrepo; pair demo-21.3.2 "mirror bytes B"; bucketput stable/demo-21.3.2.tgz "bucket bytes A"; bucketput stable/demo-21.3.2.tgz.prov "prov of A"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS"'; awsS3ObjectIdentical() { return 2; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/21/demo-21.3.2.tgz ]]" "a copy on the bucket that cannot be compared is a refusal (rc=$rc)"

# 7. fail closed: the bucket cannot be listed, no pinned key
newrepo; pair demo-21.3.2 "a"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval 'SXHELM_SIGN=enabled; releaseSigningFingerprint() { echo AAAA; }; releasePackageVerifySigner() { return 0; }; awsCmd() { if [[ "$*" == *list-objects-v2* ]]; then return 1; fi; aws "$@"; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'cannot list' '$W/o'" "a bucket that cannot be listed creates nothing (rc=$rc)"
newrepo; pair demo-21.3.2 "a"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval 'SXHELM_SIGN=enabled; releaseSigningFingerprint() { return 1; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'no pinned signing key' '$W/o'" "no pinned key: nothing can be checked, nothing is created (rc=$rc)"

# 8. the first failure stops the push
newrepo; pair demo-21.3.2 "a"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS"'; eval "$(declare -f awsS3PutImmutable | sed "1s/.*/orig_put ()/")"; awsS3PutImmutable() { [[ "$3" == 21/*.tgz ]] && return 1; orig_put "$@"; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'stopped at 21/demo-21.3.2.tgz' '$W/o' && [[ -e $B/stable/demo-21.3.2.tgz.prov && ! -e $B/21/demo-21.3.2.tgz.prov ]]" "an object that is refused stops the push, its provenance file is never sent (rc=$rc)"

# 9. make publish with signing on: a new package goes out only with its provenance file, signed by the pinned key and naming its sha256; the index never goes out otherwise
PUB='SXHELM_SIGN=enabled; '"$STUBS"'; awsS3SyncUpload "$W/repo/.reposync/stable" stable'
idx() { printf 'apiVersion: v1\nentries: {}\n' > "$M/stable/index.yaml"; }
newrepo; printf 'pkg' > "$M/stable/lone-1.0.0.tgz"; idx
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/lone-1.0.0.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'has no pair' '$W/o'" "publish with signing on refuses a package without its provenance file, and the index does not go out (rc=$rc)"
newrepo; mk stable pair-21.3.1 "pkg"; mk 21 pair-21.3.1 "pkg"; idx
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $B/stable/pair-21.3.1.tgz && -e $B/stable/pair-21.3.1.tgz.prov && -e $B/stable/index.yaml ]]" "publish with signing on accepts a signed pair that names the package (rc=$rc)"
newrepo; mk stable orphan-1.0.0 "pkg"; rm "$M/stable/orphan-1.0.0.tgz"; idx
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/index.yaml ]]" "publish with signing on refuses a provenance file without its package (rc=$rc)"
newrepo; mk stable bad-1.0.0 "pkg"; sed -i 's/^c2ln/forged/' "$M/stable/bad-1.0.0.tgz.prov"; idx
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/bad-1.0.0.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'no good signature of the pinned key' '$W/o'" "publish with signing on refuses a provenance file that the pinned key did not sign (rc=$rc)"
newrepo; mk stable wrong-1.0.0 "pkg"; printf 'other' > "$M/stable/wrong-1.0.0.tgz"; idx
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/wrong-1.0.0.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'sha256 of the package is not the one its signed provenance text names' '$W/o'" "publish with signing on refuses a package that its provenance file does not name (rc=$rc)"
newrepo; mk stable pair-21.3.1 "pkg"; mk 21 pair-21.3.1 "pkg"; idx
run eval 'SXHELM_SIGN=enabled; releaseSigningFingerprint() { return 1; }; awsS3SyncUpload "$W/repo/.reposync/stable" stable' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/pair-21.3.1.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'no pinned signing key' '$W/o'" "publish with signing on and no pinned key uploads nothing (rc=$rc)"
# the real shapes: an unsigned version that the bucket already serves (chaos-monkey 21.3.313, before the signature) does not stop the publish: the rule is for what is created
newrepo; mkdir -p "$M/21"; printf 'old' > "$M/21/chaos-monkey-21.3.313.tgz"; mkdir -p "$B/21"; printf 'old' > "$B/21/chaos-monkey-21.3.313.tgz"; openssl dgst -sha256 -binary "$B/21/chaos-monkey-21.3.313.tgz" | base64 -w0 > "$B/21/chaos-monkey-21.3.313.tgz.sha256"
mk 21 new-21.3.400 "new"; mk stable new-21.3.400 "new"; printf 'apiVersion: v1\nentries: {}\n' > "$M/21/index.yaml"
run eval 'SXHELM_SIGN=enabled; '"$STUBS"'; awsS3SyncUpload "$W/repo/.reposync/21" 21' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $B/21/new-21.3.400.tgz.prov && -e $B/21/index.yaml ]]" "an unsigned version that the bucket already serves does not stop a publish (only what is created is checked) (rc=$rc)"
newrepo; mkdir -p "$M/21"; printf 'old' > "$M/21/chaos-monkey-21.3.400.tgz"; printf 'apiVersion: v1\nentries: {}\n' > "$M/21/index.yaml"
run eval 'SXHELM_SIGN=enabled; '"$STUBS"'; awsS3SyncUpload "$W/repo/.reposync/21" 21' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/21/chaos-monkey-21.3.400.tgz && ! -e $B/21/index.yaml ]]" "a NEW unsigned version is refused and the index does not go out (rc=$rc)"
newrepo; printf 'pkg' > "$M/stable/lone-1.0.0.tgz"; idx
run eval 'SXHELM_SIGN=disabled; awsS3SyncUpload "$W/repo/.reposync/stable" stable' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $B/stable/lone-1.0.0.tgz ]]" "with signing off (the tests, the packages of before the signature) a lone package is still published (rc=$rc)"

# publish: the config must be the committed one, and the bytes that go out are the checked copy
newrepo; mk stable pair-21.3.1 "pkg"; mk 21 pair-21.3.1 "pkg"; idx; echo "# changed" >> "$W/repo/.tools/config"
run eval "$PUB" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/pair-21.3.1.tgz ]] && grep -q 'differs from HEAD' '$W/o'" "publish with signing on refuses a .tools/config that is not the committed one (rc=$rc)"
newrepo; mk stable pair-21.3.1 "pkg"; mk 21 pair-21.3.1 "pkg"; idx
run eval 'SXHELM_SIGN=enabled; '"$STUBS"'; releasePairCheck() { printf tampered > "$W/repo/.reposync/stable/pair-21.3.1.tgz"; return 0; }; awsS3SyncUpload "$W/repo/.reposync/stable" stable' > "$W/o" 2>&1; rc=$?
check "[[ \"\$(cat $B/stable/pair-21.3.1.tgz)\" == pkg ]]" "publish uploads the checked private copy, not the file of the mirror that changed after the check (rc=$rc)"

# publish checks the packages of stable AND the line before it generates, commits or uploads the first index
newrepo; mk stable pair-21.3.1 "pkg"; mk 21 pair-21.3.1 "pkg"; printf 'lone' > "$M/21/lone-21.3.9.tgz"; idx
: > "$W/repo/.tools/stable-keep.txt"; G add -- .tools/stable-keep.txt; G commit -q -m "the keep-list"; head0=$(G rev-parse HEAD)
printf 'apiVersion: v1\nentries:\n  lone:\n  - version: 21.3.9\n    digest: %s\n    urls: [%s/21/lone-21.3.9.tgz]\n' "$(printf lone | sha256sum | cut -d' ' -f1)" "$(baseu)" > "$W/gen-lone.yaml"
# the stable keep-list check is stubbed: this fixture packages are not charts (stable-keep.py reads their Chart.yaml); the line check is the one under test
FAKE_HELM_INDEX_21="$W/gen-lone.yaml" run eval 'SXHELM_SIGN=enabled; '"$STUBS"'; stableKeepCheck() { return 0; }; routerPublish' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == \"$head0\" && -z \"\$(G status --porcelain)\" && ! -e $B/stable/pair-21.3.1.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'lone-21.3.9 is not a complete identical pair on the bucket' '$W/o'" "a half pair in the line repository stops the publish before the stable index is generated, committed or uploaded (rc=$rc)"

# HP1 v3 (M13): publish-devel refuses an incomplete devel version: nothing put, nothing pushed
newrepo; mk devel demo-21.3.8 "devel pkg"; gen_index devel demo 21.3.8 > "$W/gen-devel.yaml"
FAKE_HELM_INDEX_devel="$W/gen-devel.yaml" run eval "$STUBS"'; routerPublishDevel' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -s '$W/push.log' ]] && grep -q 'demo-21.3.8 is not a complete identical pair on the bucket (0 of 2' '$W/o'" "M13: publish-devel refuses an incomplete devel version: nothing put, nothing pushed (rc=$rc)"

# FU2 (J46): publish-devel stops at a refusing entering check: the refresh is never reached and nothing is pushed
newrepo; mk devel demo-21.3.8 "devel pkg"; gen_index devel demo 21.3.8 > "$W/gen-devel.yaml"
run eval "$STUBS"'; publishEnteringCheck() { return 1; }; doHelmrepositoryRefresh() { echo REFRESH-RAN; return 0; }; routerPublishDevel' > "$W/j46" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -s '$W/push.log' ]] && ! grep -q REFRESH-RAN '$W/j46'" "FU2 J46: a refusing entering check stops publish-devel before the refresh, nothing pushed (rc=$rc)"

# HP1 v3: a whole routerPublish with complete entering versions goes through: stable, then the line, each index the one that was checked
newrepo; mk stable demo-21.3.8 "pkg8"; mk 21 demo-21.3.8 "pkg8"; idx
for k in stable/demo-21.3.8.tgz stable/demo-21.3.8.tgz.prov 21/demo-21.3.8.tgz 21/demo-21.3.8.tgz.prov; do bucketcopy "$k" "$M/$k"; done
printf 'demo-21.3.8\n' > "$W/repo/.tools/stable-keep.txt"; G add -- .tools/stable-keep.txt; G commit -q -m "the keep-list"
gen_index stable demo 21.3.8 > "$W/gen-stable.yaml"; gen_index 21 demo 21.3.8 > "$W/gen-21.yaml"
FAKE_HELM_INDEX_stable="$W/gen-stable.yaml" FAKE_HELM_INDEX_21="$W/gen-21.yaml" run eval "$STUBS"'; stableKeepCheck() { return 0; }; routerPublish' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(puts) -eq 2 ]] && grep -q 'stable/index.yaml' '$W/aws.log' && grep -q '21/index.yaml' '$W/aws.log' && grep -q 'version: 21.3.8' '$W/repo/docs/repos/21/index.yaml' && [[ -s '$W/push.log' ]]" "a whole routerPublish with complete entering versions goes through: two index files put, the checked index committed, pushed (rc=$rc)"

# HP1 v3: two entering versions, the later one incomplete: the whole publish is refused before anything is put or pushed
newrepo; mk stable demo-21.3.8 "pkg8"; mk 21 demo-21.3.8 "pkg8"; mk stable demo-21.3.9 "pkg9"; mk 21 demo-21.3.9 "pkg9"; idx
for k in stable/demo-21.3.8.tgz stable/demo-21.3.8.tgz.prov 21/demo-21.3.8.tgz 21/demo-21.3.8.tgz.prov stable/demo-21.3.9.tgz stable/demo-21.3.9.tgz.prov; do bucketcopy "$k" "$M/$k"; done
printf 'demo-21.3.8\ndemo-21.3.9\n' > "$W/repo/.tools/stable-keep.txt"; G add -- .tools/stable-keep.txt; G commit -q -m "the keep-list"
gen_index stable demo 21.3.8 21.3.9 > "$W/gen-stable.yaml"; gen_index 21 demo 21.3.8 21.3.9 > "$W/gen-21.yaml"
FAKE_HELM_INDEX_stable="$W/gen-stable.yaml" FAKE_HELM_INDEX_21="$W/gen-21.yaml" run eval "$STUBS"'; stableKeepCheck() { return 0; }; routerPublish' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -s '$W/push.log' ]] && grep -q 'demo-21.3.9 is not a complete identical pair on the bucket (2 of 4' '$W/o'" "two entering versions, the later incomplete: refused, nothing put, nothing pushed (rc=$rc)"

# HP1 v3: the noschema check runs before the stable publish pushes: an entering noschema version refuses the whole publish
newrepo; mk stable demo-21.3.8 "pkg8"; mk 21 demo-21.3.8 "pkg8"; mk noschema legacy-18.11.72-noschema "legacy"; idx
for k in stable/demo-21.3.8.tgz stable/demo-21.3.8.tgz.prov 21/demo-21.3.8.tgz 21/demo-21.3.8.tgz.prov; do bucketcopy "$k" "$M/$k"; done
printf 'demo-21.3.8\n' > "$W/repo/.tools/stable-keep.txt"; G add -- .tools/stable-keep.txt; G commit -q -m "the keep-list"
gen_index stable demo 21.3.8 > "$W/gen-stable.yaml"; gen_index 21 demo 21.3.8 > "$W/gen-21.yaml"
printf 'apiVersion: v1\nentries:\n  legacy:\n  - version: 18.11.72\n    digest: %s\n    urls: [%s/noschema/legacy-18.11.72-noschema.tgz]\n' "$(shaof "$M/noschema/legacy-18.11.72-noschema.tgz")" "$(baseu)" > "$W/gen-noschema.yaml"
FAKE_HELM_INDEX_stable="$W/gen-stable.yaml" FAKE_HELM_INDEX_21="$W/gen-21.yaml" FAKE_HELM_INDEX_noschema="$W/gen-noschema.yaml" run eval "$STUBS"'; stableKeepCheck() { return 0; }; HELM_REPO_REPUBLISH_NOSCHEMA=true; routerPublish' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -s '$W/push.log' ]] && grep -q 'would enter noschema, which is frozen' '$W/o'" "an entering noschema version refuses the whole publish before the stable push (rc=$rc)"

# v3: F1 for make publish too
# HP1 v3 (a): a new line whose docs directory is absent passes: phase A creates the directory, then the checked index is copied, put (one object) and committed
newrepo; mk stable demo-21.3.8 "pkg8"; mk 21 demo-21.3.8 "pkg8"
for k in stable/demo-21.3.8.tgz stable/demo-21.3.8.tgz.prov 21/demo-21.3.8.tgz 21/demo-21.3.8.tgz.prov; do bucketcopy "$k" "$M/$k"; done
gen_index 21 demo 21.3.8 > "$W/gen-21.yaml"; rm -rf "$W/repo/docs/repos/21"
FAKE_HELM_INDEX_21="$W/gen-21.yaml" run publishWithStage eval 'publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36 no' > "$W/na" 2>&1; rc=$?
check "[[ $rc -eq 0 && \$(puts) -eq 1 ]] && grep -q 'put-object.*--key 21/index.yaml' '$W/aws.log' && grep -q 'version: 21.3.8' '$W/repo/docs/repos/21/index.yaml' && [[ -s '$W/push.log' ]]" "HP1 v3 (a): a new line with no docs directory passes: the directory is created, one index object is put, the checked index is committed (rc=$rc)"

# HP1 v3 (c): a dangling symlink where the docs directory of the line goes refuses in phase A: no put, no copy, no commit, no push
newrepo; mk stable demo-21.3.8 "pkg8"; mk 21 demo-21.3.8 "pkg8"
for k in stable/demo-21.3.8.tgz stable/demo-21.3.8.tgz.prov 21/demo-21.3.8.tgz 21/demo-21.3.8.tgz.prov; do bucketcopy "$k" "$M/$k"; done
gen_index 21 demo 21.3.8 > "$W/gen-21.yaml"; mkdir -p "$W/repo/docs/repos"; ln -s "$W/nowhere-21" "$W/repo/docs/repos/21"
head0=$(G rev-parse HEAD)
FAKE_HELM_INDEX_21="$W/gen-21.yaml" run publishWithStage eval 'publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36 no' > "$W/nc" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -s '$W/push.log' && \"\$(G rev-parse HEAD)\" == \"$head0\" && -L '$W/repo/docs/repos/21' && ! -e '$W/nowhere-21' ]] && ! grep -q 'Copy' '$W/nc'" "HP1 v3 (c): a dangling symlink in place of the line docs directory refuses in phase A: no put, no copy, no commit, no push (rc=$rc)"

# v3: F1 for make publish too: the new pairs of stable and of the line of the MAJOR must have the same bytes, and a pair of another line is never the partner
PUB21='SXHELM_SIGN=enabled; '"$STUBS"'; awsS3SyncUpload "$W/repo/.reposync/21" 21'
PUBST='SXHELM_SIGN=enabled; '"$STUBS"'; awsS3SyncUpload "$W/repo/.reposync/stable" stable'
newrepo; mk stable demo-21.3.7 "stable bytes"; mk 21 demo-21.3.7 "line bytes"; idx
run eval "$PUBST" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/demo-21.3.7.tgz && ! -e $B/stable/index.yaml ]] && grep -q 'the copy in 21 is missing or has other bytes' '$W/o'" "publish: new pairs that differ between stable and the line are refused (rc=$rc)"
newrepo; mk stable demo-21.3.7 "stable bytes"; bucketcopy 21/demo-21.3.7.tgz <(printf 'served line bytes'); bucketcopy 21/demo-21.3.7.tgz.prov "$M/stable/demo-21.3.7.tgz.prov"; idx
run eval "$PUBST" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/demo-21.3.7.tgz ]] && grep -q 'already on the bucket has other bytes' '$W/o'" "publish: a new stable copy that differs from a served line copy is refused (rc=$rc)"
newrepo; mk stable demo-20.1.1 "bytes"; mk 21 demo-20.1.1 "bytes"; idx
run eval "$PUBST" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/stable/demo-20.1.1.tgz ]] && grep -q 'copy in 20 is missing' '$W/o'" "publish: the partner of a 20.x version is the line 20, not the main line (rc=$rc)"
run eval "$PUB21" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/21/demo-20.1.1.tgz ]] && grep -q 'cannot be in the repository 21' '$W/o'" "publish: a version of another major in the line directory is refused (rc=$rc)"
newrepo; mk stable demo-21.3.7 "bytes"; mk 21 demo-21.3.7 "bytes"; bucketcopy stable/demo-21.3.7.tgz "$M/stable/demo-21.3.7.tgz"; idx
run eval "$PUB21" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && ! -e $B/21/demo-21.3.7.tgz ]] && grep -q 'half published' '$W/o'" "publish: the line pair of a version whose stable pair is half published (the package alone is on the bucket) is not created (rc=$rc)"
newrepo; mk stable demo-21.3.7 "bytes"; mk 21 demo-21.3.7 "bytes"; bucketcopy stable/demo-21.3.7.tgz "$M/stable/demo-21.3.7.tgz"
push
check "[[ $rc -ne 0 && ! -e $B/21/demo-21.3.7.tgz ]] && grep -q 'half published' '$W/o'" "sync-push: the line pair of a half published version (the dead version of a retry) is not created (rc=$rc)"

# the committed index that cannot be read is a refusal, never "no digest to compare" (a failing git, in a shell without pipefail)
newrepo; pair demo-21.3.2 "bytes"; mkdir -p "$W/repo/docs/repos/stable"; printf 'apiVersion: v1\nentries: {}\n' > "$W/repo/docs/repos/stable/index.yaml"; G add -A; G commit -q -m idx
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS"'; set +o pipefail; git() { if [[ "$*" == *"show HEAD:docs/repos"* ]]; then return 1; fi; command git "$@"; }; routerSyncToS3' > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'committed index of stable cannot be read' '$W/o' && grep -q 'refused in the other repository of its pair' '$W/o'" "a committed index that cannot be read refuses the pair AND the same version in the other repository, in a shell without pipefail (rc=$rc)"

# v3: the signing is required by the cli itself (./sx-helm skips .tools/run), and the config blobs are compared, not git diff
for fn in routerPublish routerPublishDevel routerArchive routerArchiveLegacy routerSyncToS3; do
  newrepo; run eval "SXHELM_SIGN=disabled; $fn" > "$W/o" 2>&1; rc=$?
  check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'signing is not enabled' '$W/o'" "$fn refuses a configuration where signing is not enabled, whatever the router that called it (rc=$rc)"
done
newrepo; mk stable demo-21.3.2 "bytes"; mk 21 demo-21.3.2 "bytes"; idx; G update-index --assume-unchanged .tools/config; echo "# hidden" >> "$W/repo/.tools/config"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'differs from HEAD' '$W/o'" "sync-push refuses a .tools/config edited under assume-unchanged (rc=$rc)"
run eval "$PUBST" > "$W/o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'differs from HEAD' '$W/o'" "and so does publish (rc=$rc)"
newrepo; mk stable demo-21.3.2 "bytes"; mk 21 demo-21.3.2 "bytes"; G update-index --skip-worktree docs/pgp_keys.asc; echo "x" >> "$W/repo/docs/pgp_keys.asc"
push
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'differs from HEAD' '$W/o'" "sync-push refuses public keys edited under skip-worktree (rc=$rc)"

# a signal during the puts removes the private copies and names the half published pair; the put that is in flight may have landed: it is looked up and counted
SLOWPUT='eval "$(declare -f awsS3PutImmutable | sed "1s/.*/orig_put ()/")"; n=0; awsS3PutImmutable() { n=$((n + 1)); if [[ $n -ge ${KILLAT:-2} ]]; then if [[ -n "${LAND:-}" ]]; then orig_put "$@"; fi; kill -TERM $BASHPID; sleep 5; fi; orig_put "$@"; }'
newrepo; mk stable demo-21.3.2 "bytes"; mk 21 demo-21.3.2 "bytes"
KILLAT=2 LAND= RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS; $SLOWPUT"'; routerSyncToS3; echo "after: $?"' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 143 ]] && ! grep -q '^after:' '$W/o' && grep -q 'interrupted by SIGTERM' '$W/o' && grep -q 'HALF PUBLISHED' '$W/o' && ! grep -q 'counted as created' '$W/o' && [[ -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/demo-21.3.2.tgz.prov ]]" "a SIGTERM during the second put, which did not land: the package that went out is named HALF PUBLISHED, the in-flight key is not counted (rc=$rc)"
newrepo; mk stable demo-21.3.2 "bytes"; mk 21 demo-21.3.2 "bytes"
KILLAT=1 LAND=yes RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval "$STUBS; $SLOWPUT"'; routerSyncToS3; echo "after: $?"' > "$W/o" 2>&1; rc=$?
check "[[ $rc -eq 143 ]] && ! grep -q '^after:' '$W/o' && grep -q 'stable/demo-21.3.2.tgz is on the bucket with these bytes: counted as created' '$W/o' && grep -q 'HALF PUBLISHED' '$W/o' && [[ -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/demo-21.3.2.tgz.prov ]] && [[ \$(find '$W/tmp' -mindepth 1 -maxdepth 1 -type d | wc -l) -eq 0 ]]" "a SIGTERM during the put of the package that lands: counted as created, named HALF PUBLISHED, private copies removed, rc 143 (rc=$rc)"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
