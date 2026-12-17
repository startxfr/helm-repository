#!/usr/bin/env bash
# Tests (real cli-s3 and cli, a fake bucket that is a directory, fake aws, curl and helm, no network) of the immutable publication
# (ADR-0009, WP-0002 phase 0): a published package or provenance file is never replaced, a sync never deletes, the index that goes out keeps
# every version, digest and url of the one that is served, a delete names the keys of one chart and needs the owner's confirmation, and
# every aws call carries the profile when one is set.
# Isolation as in the other release tests: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files /dev/null. Usage: tests/release/immutable-publication.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
export FAKE_CURL_LOG="$W/curl.log"; : > "$FAKE_CURL_LOG"
B=$FAKE_S3_DIR/sx-helm-repository-prod
sha() { sha256sum "$1" | cut -d' ' -f1; }
put() { mkdir -p "$(dirname "$B/$1")"; printf '%s' "$2" > "$B/$1"; openssl dgst -sha256 -binary "$B/$1" | base64 -w0 > "$B/$1.sha256"; }
file() { printf '%s' "$2" > "$W/$1"; echo "$W/$1"; }
puts() { grep -c 'put-object' "$W/aws.log"; }
newrepo() { cat "$W/aws.log" >> "$W/aws-all.log" 2>/dev/null; mkrepo; reset_logs; rm -rf "$FAKE_S3_DIR" "$FAKE_SERVED"; mkdir -p "$B" "$FAKE_SERVED"; unset FAKE_S3_NO_CHECKSUM FAKE_S3_COMPOSITE FAKE_S3_MULTIPART FAKE_S3_HEAD_STATUS FAKE_CURL_CODE FAKE_HELM_INDEX INDEX_ALLOW_REMOVE; }

# 1. a package or provenance file is created once, never replaced
newrepo; put stable/demo-21.3.2.tgz "published bytes"
run awsS3FileUpload "$(file demo-21.3.2.tgz 'other bytes')" stable > "$W/o1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'other bytes: refused' '$W/o1' && [[ \"\$(cat $B/stable/demo-21.3.2.tgz)\" == 'published bytes' ]] && [[ \$(puts) -eq 0 ]]" "an existing package with other bytes is refused, the object is unchanged, no put-object"
run awsS3FileUpload "$(file demo-21.3.2.tgz 'published bytes')" stable > "$W/o2" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'identical: skipped' '$W/o2' && [[ \$(puts) -eq 0 ]]" "the same bytes published twice are skipped (SHA-256 checksum), no put-object"
run awsS3FileUpload "$(file demo-21.3.3.tgz 'new package')" stable > "$W/o3" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(cat $B/stable/demo-21.3.3.tgz)\" == 'new package' ]] && grep -q 'put-object.*--if-none-match \\*.*--checksum-algorithm SHA256' '$W/aws.log'" "a new package is created with a conditional write (If-None-Match: *) and a SHA-256 checksum"
run awsS3FileUpload "$(file demo-21.3.3.tgz.prov 'new provenance')" stable > "$W/o3b" 2>&1
check "[[ \"\$(cat $B/stable/demo-21.3.3.tgz.prov)\" == 'new provenance' ]] && ! grep -q 's3 cp' '$W/aws.log'" "a provenance file is created the same way and no package or provenance goes through s3 cp"
run awsS3FileUpload "$(file notes.txt 'plain')" stable > "$W/o3c" 2>&1
check "grep -q '^aws s3 cp .*notes.txt' '$W/aws.log'" "a file that is neither a package nor a provenance file still goes through s3 cp"

# 2. no proof, no overwrite: no checksum on S3 (an object uploaded in several parts), or an unreadable answer
newrepo; put stable/old-1.0.0.tgz "multipart bytes"
FAKE_S3_NO_CHECKSUM=1 FAKE_S3_MULTIPART=1 run awsS3FileUpload "$(file old-1.0.0.tgz 'multipart bytes')" stable > "$W/o4" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'identical: skipped' '$W/o4' && grep -q 'curl.*--proto =https' '$FAKE_CURL_LOG' && [[ \$(puts) -eq 0 ]]" "no checksum on S3: the object is downloaded over https and compared by SHA-256, identical is skipped"
FAKE_S3_NO_CHECKSUM=1 FAKE_S3_MULTIPART=1 run awsS3FileUpload "$(file old-1.0.0.tgz 'different bytes')" stable > "$W/o5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ \"\$(cat $B/stable/old-1.0.0.tgz)\" == 'multipart bytes' ]] && [[ \$(puts) -eq 0 ]]" "no checksum on S3 and different bytes: refused"
FAKE_S3_NO_CHECKSUM=1 FAKE_CURL_CODE=500 run awsS3FileUpload "$(file old-1.0.0.tgz 'multipart bytes')" stable > "$W/o6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot be downloaded to compare' '$W/o6' && [[ \$(puts) -eq 0 ]]" "no checksum and the download fails: refused (never overwritten on a doubt)"
# 2b. a composite checksum ("<base64>-<parts>", a multipart upload) is no proof: it is treated as absent and the object is downloaded and compared
newrepo; put stable/old-1.0.0.tgz "multipart bytes"
: > "$FAKE_CURL_LOG"
FAKE_S3_COMPOSITE=1 FAKE_S3_MULTIPART=1 run awsS3FileUpload "$(file old-1.0.0.tgz 'multipart bytes')" stable > "$W/o4b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'identical: skipped' '$W/o4b' && grep -q 'curl.*--proto =https' '$FAKE_CURL_LOG' && [[ \$(puts) -eq 0 ]]" "a composite checksum on S3: the object is downloaded and compared by SHA-256, identical is kept"
FAKE_S3_COMPOSITE=1 FAKE_S3_MULTIPART=1 run awsS3FileUpload "$(file old-1.0.0.tgz 'different bytes')" stable > "$W/o4c" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'other bytes: refused' '$W/o4c' && [[ \"\$(cat $B/stable/old-1.0.0.tgz)\" == 'multipart bytes' ]] && [[ \$(puts) -eq 0 ]]" "a composite checksum and different bytes: refused, the object is unchanged"
FAKE_S3_COMPOSITE=1 FAKE_CURL_CODE=500 run awsS3FileUpload "$(file old-1.0.0.tgz 'multipart bytes')" stable > "$W/o4d" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot be downloaded to compare' '$W/o4d' && [[ \$(puts) -eq 0 ]]" "a composite checksum and the download fails: refused (no proof, no overwrite)"

FAKE_S3_HEAD_STATUS=403 run awsS3FileUpload "$(file new-1.0.0.tgz 'x')" stable > "$W/o7" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot tell whether' '$W/o7' && [[ \$(puts) -eq 0 ]] && [[ ! -e $B/stable/new-1.0.0.tgz ]]" "an answer that is not a clean 404 (here 403) refuses the upload"

# 3. a publish syncs packages first, never replaces one, and no index goes out when a package is refused
newrepo; mkdir -p "$W/repo/.reposync/stable"
printf '%s' 'same size!!!' > "$W/repo/.reposync/stable/demo-1.tgz"; printf 'apiVersion: v1\nentries: {}\n' > "$W/repo/.reposync/stable/index.yaml"; printf '%s' 'brand new' > "$W/repo/.reposync/stable/demo-2.tgz"
put stable/demo-1.tgz "other bytes!"
run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o8" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ \"\$(cat $B/stable/demo-1.tgz)\" == 'other bytes!' ]] && [[ ! -e $B/stable/index.yaml ]] && ! grep -q 's3 sync' '$W/aws.log'" "a package that exists with other bytes (same size) fails the publish: no replacement, no index uploaded, no sync"
printf '%s' 'other bytes!' > "$W/repo/.reposync/stable/demo-1.tgz"
run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o9" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(cat $B/stable/demo-2.tgz)\" == 'brand new' ]] && [[ -e $B/stable/index.yaml ]] && grep -q 's3 sync.*--exclude \\*.tgz --exclude \\*.prov' '$W/aws.log' && ! grep -q -e '--delete' '$W/aws.log'" "a consistent mirror: the new package is created, the index is synced without the packages and without --delete"

# 3b. a multipart object with the same size and other bytes is not "already there": the SHA-256 decides, in the bulk publish path too
newrepo; mkdir -p "$W/repo/.reposync/stable"; printf 'apiVersion: v1\nentries: {}\n' > "$W/repo/.reposync/stable/index.yaml"
printf '%s' 'AAAA' > "$W/repo/.reposync/stable/mp-1.tgz"; put stable/mp-1.tgz "BBBB"
FAKE_S3_MULTIPART=1 run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o8b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'multipart) is not proved identical' '$W/o8b' && [[ \"\$(cat $B/stable/mp-1.tgz)\" == 'BBBB' ]] && [[ ! -e $B/stable/index.yaml ]] && ! grep -q 's3 sync' '$W/aws.log'" "a multipart object with the same size and other bytes (checksum on S3) fails the publish before any index goes out"
FAKE_S3_MULTIPART=1 FAKE_S3_NO_CHECKSUM=1 run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o8c" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'multipart) is not proved identical' '$W/o8c' && [[ ! -e $B/stable/index.yaml ]]" "the same without a checksum on S3 (compared by download): refused too"
printf '%s' 'BBBB' > "$W/repo/.reposync/stable/mp-1.tgz"
FAKE_S3_MULTIPART=1 FAKE_S3_NO_CHECKSUM=1 run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o8d" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ -e $B/stable/index.yaml ]] && ! grep -q 'put-object.*mp-1' '$W/aws.log'" "a multipart object proved identical by download is kept and the publish goes on"

# 4. make sync-push: only the keys that do not exist, nothing replaced, nothing deleted
newrepo; mkdir -p "$W/repo/.reposync/stable"; printf '%s' 'local version' > "$W/repo/.reposync/stable/index.yaml"; printf '%s' 'local new' > "$W/repo/.reposync/stable/fresh.txt"
put stable/index.yaml "served version"; put stable/only-remote.tgz "remote only"
run routerSyncToS3 > "$W/o10" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(cat $B/stable/index.yaml)\" == 'served version' ]] && [[ \"\$(cat $B/stable/fresh.txt)\" == 'local new' ]] && [[ -e $B/stable/only-remote.tgz ]] && ! grep -q 's3 sync' '$W/aws.log' && ! grep -q -e '--delete' '$W/aws.log' && ! grep -q 's3 rm' '$W/aws.log'" "sync-push creates the missing keys only: the served index is not replaced, the remote-only package is not deleted, no sync, no rm"

# 5. the index that goes out keeps every served version, digest and url (on release-21: the stable index follows its keep-list,
#    tests/release/stable-keep.sh)
INDEX_SERVED='apiVersion: v1\nentries:\n  demo:\n  - version: 1.0.0\n    digest: aaa\n    urls: [https://example.invalid/21/demo-1.0.0.tgz]\n'
served_index() { mkdir -p "$FAKE_SERVED/21"; printf "$INDEX_SERVED" > "$FAKE_SERVED/21/index.yaml"; }
publish() { mkdir -p "$W/repo/docs/repos/21"; run doHelmrepositoryRefresh release-21 21 "https://example.invalid" Publish 36 no; }
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"; mkdir -p "$W/repo/docs/repos/21"; echo "docs index before" > "$W/repo/docs/repos/21/index.yaml"; G add -A; G commit -q -m idx >/dev/null 2>&1
publish > "$W/o11" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-1.0.0 is served and missing' '$W/o11' && grep -q 'nothing published' '$W/o11' && ! grep -q 's3 sync\|put-object' '$W/aws.log' && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "a mirror that misses a served version refuses the publish: no upload, the repository index file is unchanged"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 1.0.0\n    digest: bbb\n    urls: [https://example.invalid/21/demo-1.0.0.tgz]\n' > "$W/new.yaml"
FAKE_HELM_INDEX="$W/new.yaml" publish > "$W/o12" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-1.0.0 has another digest' '$W/o12' && ! grep -q 's3 sync' '$W/aws.log'" "the same version with another digest is refused"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 1.0.0\n    digest: aaa\n    urls: [https://evil.invalid/demo-1.0.0.tgz]\n' > "$W/new.yaml"
FAKE_HELM_INDEX="$W/new.yaml" publish > "$W/o13" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-1.0.0 has other urls' '$W/o13' && ! grep -q 's3 sync' '$W/aws.log'" "the same version and digest with other urls is refused"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 1.0.0\n    digest: aaa\n    urls: [https://example.invalid/21/demo-1.0.0.tgz]\n  - version: 1.0.1\n    digest: ccc\n    urls: [https://example.invalid/21/demo-1.0.1.tgz]\n' > "$W/new.yaml"
FAKE_HELM_INDEX="$W/new.yaml" publish > "$W/o14" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'demo-1.0.1' '$W/repo/docs/repos/21/index.yaml' && grep -q 'push' '$W/push.log'" "an index that keeps what is served and adds a version goes out (rc=$rc)"
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"
INDEX_ALLOW_REMOVE="demo-1.0.0" publish > "$W/o15" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'removed on purpose: demo-1.0.0' '$W/o15' && G log -1 --format=%B | grepq -q 'Versions removed on purpose (INDEX_ALLOW_REMOVE): demo-1.0.0'" "INDEX_ALLOW_REMOVE with the named version lets that version go, says so and names it in the index commit message"
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"
INDEX_ALLOW_REMOVE="demo-9.9.9" publish > "$W/o16" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-1.0.0 is served and missing' '$W/o16'" "INDEX_ALLOW_REMOVE naming another version does not help"

# 6. the served index must be readable: 404 only for a new repository, any other answer refuses; https only
newrepo; mkdir -p "$W/repo/.reposync/21"; rm -f "$W/repo/docs/repos/21/index.yaml"; G add -A; G commit -q -m noidx >/dev/null 2>&1
publish > "$W/o17" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'serves no index yet: new repository' '$W/o17'" "404 and no local index: a new repository, allowed"
newrepo; mkdir -p "$W/repo/.reposync/21"; mkdir -p "$W/repo/docs/repos/21"; echo "docs index" > "$W/repo/docs/repos/21/index.yaml"; G add -A; G commit -q -m idx
publish > "$W/o18" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot read the served index' '$W/o18' && ! grep -q 's3 sync' '$W/aws.log'" "404 but a local index exists: refused"
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"
FAKE_CURL_CODE=500 publish > "$W/o19" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'HTTP 500' '$W/o19' && ! grep -q 's3 sync' '$W/aws.log'" "an HTTP error on the served index refuses the publish"
check "[[ -s '$FAKE_CURL_LOG' ]] && ! grep -v -e '--proto =https' '$FAKE_CURL_LOG' | grepq -q ." "every curl call of the tooling is https only"

# 7. deleting a chart: only its keys, listed, with the owner's confirmation
newrepo
for k in stable/demo-1.0.0.tgz stable/demo-1.0.0.tgz.prov 21/demo-1.0.0.tgz stable/demo-extra-1.0.0.tgz stable/other-1.0.0.tgz; do put "$k" "$k"; done
run awsS3DeleteChart demo > "$W/o20" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'RELEASE_CONFIRM_S3_DELETE=yes' '$W/o20' && grep -q 'stable/demo-1.0.0.tgz.prov' '$W/o20' && [[ \$(find $B -type f ! -name '*.sha256' | wc -l) -eq 5 ]] && ! grep -q 's3 rm' '$W/aws.log'" "without RELEASE_CONFIRM_S3_DELETE the keys are listed and nothing is deleted"
RELEASE_CONFIRM_S3_DELETE=yes INTERACTIVE=true run awsS3DeleteChart demo <<< "wrong" > "$W/o21" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ \$(find $B -type f ! -name '*.sha256' | wc -l) -eq 5 ]] && ! grep -q 's3 rm' '$W/aws.log'" "a wrong typed confirmation deletes nothing"
RELEASE_CONFIRM_S3_DELETE=yes INTERACTIVE=true run awsS3DeleteChart demo <<< "demo" > "$W/o22" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(grep -c 's3 rm' '$W/aws.log') -eq 3 ]] && [[ -e $B/stable/demo-extra-1.0.0.tgz && -e $B/stable/other-1.0.0.tgz ]] && [[ ! -e $B/stable/demo-1.0.0.tgz && ! -e $B/21/demo-1.0.0.tgz ]]" "the confirmed delete removes the three keys of that chart only (not demo-extra, not another chart)"
newrepo; for k in stable/demo-1.0.0.tgz stable/demo-1.0.1.tgz; do put "$k" "$k"; done
deleted_versions() { awsS3DeleteChart demo >/dev/null 2>&1; echo "$S3_DELETED_VERSIONS"; }
RELEASE_CONFIRM_S3_DELETE=yes INTERACTIVE=false run deleted_versions > "$W/o23" 2>&1
check "[[ \"\$(tr -s ' \n' ' ' < $W/o23 | sed 's/ \$//')\" == 'demo-1.0.0 demo-1.0.1' ]]" "the versions removed are named for INDEX_ALLOW_REMOVE"
run awsS3DeleteChart "../x; rm" > "$W/o24" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'is not a chart name' '$W/o24'" "a chart name that is not a chart name is refused"

# 8. a sync never deletes, whoever asks
newrepo
run awsS3UploadDir "$W/repo/.reposync" "" sx-helm-repository-prod --delete > "$W/o25" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'never deletes' '$W/o25' && ! grep -q 's3 sync' '$W/aws.log'" "awsS3UploadDir refuses --delete"

# 9. the profile: every aws call carries it when HELM_REPO_AWSPROFILE is set
newrepo; sed -i 's/^HELM_REPO_AWSPROFILE=.*/HELM_REPO_AWSPROFILE="publisher"/' "$W/repo/.tools/config"
run awsS3FileUpload "$(file p-1.tgz 'profile')" stable > "$W/o26" 2>&1
printf '%s' 'x' > "$W/repo/.reposync/stable-x.tgz" 2>/dev/null
run awsS3SyncUpload "$W/repo/.reposync/stable" stable > "$W/o27" 2>&1
check "[[ \$(calls '$W/aws.log') -ge 4 ]] && ! grep -v '^aws --profile publisher ' '$W/aws.log' | grepq -q ." "every aws call carries --profile publisher ($(calls "$W/aws.log") calls)"
check "grep -q '^HELM_REPO_AWSPROFILE=\"\"' '$ROOT/.tools/config'" "the profile is empty by default in .tools/config"

# 10. whatever happened above, over every aws call of every scenario
cat "$W/aws.log" >> "$W/aws-all.log"
check "[[ \$(wc -l < '$W/aws-all.log') -gt 50 ]] && ! grep 's3 sync' '$W/aws-all.log' | grepq -q -e '--delete'" "no scenario ever sent s3 sync --delete to aws ($(wc -l < "$W/aws-all.log") calls seen)"
check "! grep 's3 cp' '$W/aws-all.log' | grepq -q -e '\.tgz' -e '\.prov'" "no scenario ever sent a package or a provenance file through s3 cp"
check "! grep 's3api put-object' '$W/aws-all.log' | grep -v -e '--if-none-match' | grepq -q ." "every put-object carried If-None-Match"
echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
