#!/usr/bin/env bash
# Tests (real cli-s3 and cli, a fake bucket that is a directory, fake aws, curl and helm, no network) of the immutable publication
# (ADR-0009, WP-0002 phase 0): a published package or provenance file is never replaced, a sync never deletes, the index that goes out keeps
# every version, digest and url of the one that is served, a delete names the keys of one chart and needs the owner's confirmation, and
# every aws call carries the profile when one is set.
# Isolation as in the other release tests: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files /dev/null. Usage: tests/release/immutable-publication.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
export FIXTURE_REMOTES=yes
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

# 1b. a release stops at the first upload that fails (stable package, stable provenance, line package, line provenance), the mirror is put back
# equal to the bucket, and the command that is printed to release the chart again works (the chaos 21.3.501 pair)
M=$W/repo/.reposync
strip() { sed -i -E 's/\x1b\[[0-9;]*m//g' "$@"; }
# A file of the version in the mirror before the run, and a mirror directory that is missing or unusable, are refused BEFORE the bump (releaseStrayInMirror and releaseMirrorUnusable,
# tested in groups.sh). The tests below are about the second line of defence, releaseStageCopy, when a file or a mode changes between those checks and the copy: both checks are
# switched off for them (test only: the two functions are defined in the cli and no variable reads NOSTRAY).
NOSTRAY='releaseStrayInMirror() { return 1; }; releaseMirrorUnusable() { return 1; }; '
SIGNED='SXHELM_SIGN=enabled; releaseSigningPreflight() { return 0; }; routerChartPackage() { tar czf "$PROJECT_CHARTPATH/demo-21.3.2.tgz" -C "$PROJECT_CHARTPATH" demo; echo "provenance" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz.prov"; }'
# signing is stubbed above (the signature itself is tested in package-signer.sh): the package and its provenance file are made by the stub
newrepo; put stable/demo-21.3.2.tgz "published bytes"
run eval "$SIGNED"'; routerChartRelease demo auto 21.3.2 "stable package refused"' > "$W/o3d" 2>&1; rc=$?
strip "$W/o3d"
check "[[ $rc -ne 0 ]] && grep -q 'upload of demo-21.3.2.tgz to stable failed' '$W/o3d' && [[ \$(puts) -eq 0 ]] && ! grep -q 'demo-21.3.2.tgz.prov' '$W/aws.log' && ! grep -q 'bucket sx-helm-repository-prod --key 21/' '$W/aws.log'" "stable package refused: its provenance file is never attempted, nothing goes to the line repository, rc=$rc"
check "[[ ! -e $M/stable/demo-21.3.2.tgz && ! -e $M/stable/demo-21.3.2.tgz.prov && ! -e $M/21/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz.prov ]] && grep -q 'stable/demo-21.3.2.tgz: refused, removed from the mirror' '$W/o3d' && grep -q 'stable/demo-21.3.2.tgz.prov: not attempted, removed from the mirror' '$W/o3d' && grep -q '21/demo-21.3.2.tgz: not attempted, removed' '$W/o3d'" "the four copies of the run are removed from the mirror and each key is reported"
check "grep -q 'make release CHART=demo VERSION=21.3.3' '$W/o3d'" "the report prints the command that releases the chart again"
SIGNED3=${SIGNED//21.3.2/21.3.3}
# the release gates read the committed index of the main release: an empty one (nothing is published yet)
mkdir -p "$W/repo/docs/repos/21"; printf 'apiVersion: v1\nentries: {}\n' > "$W/repo/docs/repos/21/index.yaml"; G add docs/repos/21/index.yaml; G commit -q -m "an empty index"
run eval "$SIGNED3"'; routerChartRelease demo auto 21.3.3 "retry"' > "$W/o3h" 2>&1; rc=$?
strip "$W/o3h"
check "[[ $rc -eq 0 && -e $B/stable/demo-21.3.3.tgz && -e $B/21/demo-21.3.3.tgz.prov ]]" "the command that is printed (the next version) releases the chart: the four objects are created (rc=$rc)"

newrepo; put stable/demo-21.3.2.tgz.prov "published provenance"
run eval "$SIGNED"'; routerChartRelease demo auto 21.3.2 "provenance refused"' > "$W/o3f" 2>&1; rc=$?
strip "$W/o3f"
check "[[ $rc -ne 0 ]] && grep -q 'upload of demo-21.3.2.tgz.prov to stable failed' '$W/o3f' && [[ -e $B/stable/demo-21.3.2.tgz ]] && [[ ! -e $B/21/demo-21.3.2.tgz ]] && [[ ! -e $B/21/demo-21.3.2.tgz.prov ]]" "stable package created, stable provenance refused: nothing goes to the line repository, rc=$rc"
check "[[ -e $M/stable/demo-21.3.2.tgz && ! -e $M/stable/demo-21.3.2.tgz.prov && ! -e $M/21/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz.prov ]] && grep -q 'stable/demo-21.3.2.tgz: in the bucket and in the mirror' '$W/o3f' && grep -q 'stable/demo-21.3.2.tgz.prov: refused, removed from the mirror' '$W/o3f' && grep -q '21/demo-21.3.2.tgz.prov: not attempted, removed' '$W/o3f'" "the uploaded package stays in the mirror, the refused provenance file and the two line copies are removed"

newrepo; put 21/demo-21.3.2.tgz "published bytes"
run eval "$SIGNED"'; routerChartRelease demo auto 21.3.2 "line package refused"' > "$W/o3e" 2>&1; rc=$?
strip "$W/o3e"
check "[[ $rc -ne 0 ]] && grep -q 'upload of demo-21.3.2.tgz to 21 failed' '$W/o3e' && [[ \"\$(cat $B/21/demo-21.3.2.tgz)\" == 'published bytes' ]] && [[ -e $B/stable/demo-21.3.2.tgz && -e $B/stable/demo-21.3.2.tgz.prov ]] && [[ ! -e $B/21/demo-21.3.2.tgz.prov ]]" "stable pair created, line package refused: its provenance file is never attempted, rc=$rc"
check "[[ -e $M/stable/demo-21.3.2.tgz && -e $M/stable/demo-21.3.2.tgz.prov && ! -e $M/21/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz.prov ]] && grep -q '21/demo-21.3.2.tgz: refused, removed from the mirror' '$W/o3e' && grep -q '21/demo-21.3.2.tgz.prov: not attempted, removed' '$W/o3e'" "the stable pair stays in the mirror (it is in the bucket), the line copies are removed"

# a file that was in the mirror before the run is never removed, a mirror copy with other bytes is never replaced
newrepo; put stable/demo-21.3.2.tgz "published bytes"; mkdir -p "$M/stable"; printf 'mirror bytes' > "$M/stable/demo-21.3.2.tgz"
run eval "$NOSTRAY$SIGNED"'; routerChartRelease demo auto 21.3.2 "mirror copy with other bytes"' > "$W/o3i" 2>&1; rc=$?
strip "$W/o3i"
check "[[ $rc -ne 0 ]] && [[ \"\$(cat $M/stable/demo-21.3.2.tgz)\" == 'mirror bytes' ]] && grep -q 'already exists in the mirror with other bytes' '$W/o3i' && [[ \$(puts) -eq 0 ]]" "a mirror copy with other bytes is not replaced and not removed, nothing is uploaded, rc=$rc"
check "[[ ! -e $W/repo/charts/demo-21.3.2.tgz && ! -e $W/repo/charts/demo-21.3.2.tgz.prov ]] && grep -q 'removed from the chart directory: demo-21.3.2.tgz' '$W/o3i'" "the package and its provenance file left in the chart directory by the failed run are removed and named"

# a mirror that already holds an IDENTICAL copy is not an error: the copy stays, the source is not left behind, the upload goes on
newrepo; mkdir -p "$M/stable"; printf 'same bytes' > "$M/stable/demo-21.3.2.tgz"
run eval "$NOSTRAY"'SXHELM_SIGN=disabled; routerChartPackage() { printf "same bytes" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; }; routerChartRelease demo auto 21.3.2 "identical mirror copy"' > "$W/o3n" 2>&1; rc=$?
check "[[ $rc -eq 0 && -e $M/stable/demo-21.3.2.tgz && -e $B/stable/demo-21.3.2.tgz && -e $B/21/demo-21.3.2.tgz && ! -e $W/repo/charts/demo-21.3.2.tgz ]]" "a mirror copy with the same bytes is kept, the package of the chart directory is not left behind, the objects are created (rc=$rc)"

# the copy of the upload that failed is looked up in the bucket before it is removed: a put that landed (the bytes are there) must not cost the mirror a key
newrepo; put stable/demo-21.3.2.tgz "same bytes"
run eval 'SXHELM_SIGN=disabled; routerChartPackage() { printf "same bytes" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; }; releaseUploadObject() { return 1; }; routerChartRelease demo auto 21.3.2 "put that landed"' > "$W/o3o" 2>&1; rc=$?
strip "$W/o3o"
check "[[ $rc -ne 0 && -e $M/stable/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz ]] && grep -q 'stable/demo-21.3.2.tgz: refused, but the bucket holds these very bytes: kept in the mirror' '$W/o3o'" "a refused upload whose bytes are in the bucket keeps its copy in the mirror, the other copies are removed (rc=$rc)"
newrepo
FAKE_S3_HEAD_STATUS=403 run eval 'SXHELM_SIGN=disabled; routerChartPackage() { printf "same bytes" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; }; releaseUploadObject() { return 1; }; routerChartRelease demo auto 21.3.2 "bucket unreadable"' > "$W/o3p" 2>&1; rc=$?
strip "$W/o3p"
check "[[ $rc -ne 0 && -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'the bucket could not be read to tell: kept in the mirror' '$W/o3p'" "when the bucket cannot be read the copy is kept, never removed on a doubt (rc=$rc)"
newrepo; put stable/demo-21.3.2.tgz "published other bytes"
run eval 'SXHELM_SIGN=disabled; routerChartPackage() { printf "same bytes" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; }; routerChartRelease demo auto 21.3.2 "other bytes in the bucket"' > "$W/o3q" 2>&1; rc=$?
strip "$W/o3q"
check "[[ $rc -ne 0 && ! -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'stable/demo-21.3.2.tgz: refused, removed from the mirror' '$W/o3q'" "a refused upload whose object holds other bytes in the bucket is removed from the mirror (rc=$rc)"

# an identical object already in the bucket is a success, its copy stays
newrepo
SAME='SXHELM_SIGN=disabled; routerChartPackage() { printf "same bytes" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; }'
put stable/demo-21.3.2.tgz "same bytes"; put 21/demo-21.3.2.tgz "same bytes"
run eval "$SAME"'; routerChartRelease demo auto 21.3.2 "identical objects"' > "$W/o3j" 2>&1; rc=$?
strip "$W/o3j"
check "[[ $rc -eq 0 && \$(puts) -eq 0 && -e $M/stable/demo-21.3.2.tgz && -e $M/21/demo-21.3.2.tgz ]] && grep -q 'identical: skipped' '$W/o3j'" "objects already in the bucket with the same bytes are skipped as a success, the copies stay (rc=$rc)"

# a failed mv (the package is not where the release expects it) stops the release and removes nothing that existed
newrepo
run eval 'SXHELM_SIGN=disabled; routerChartPackage() { true; }; routerChartRelease demo auto 21.3.2 "no package"' > "$W/o3k" 2>&1; rc=$?
strip "$W/o3k"
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'mv .* failed' '$W/o3k'" "a package that cannot be moved stops the release before any upload (rc=$rc)"

# a signed release whose provenance file is missing stops before any upload, the package already moved to the mirror is removed
newrepo
run eval 'SXHELM_SIGN=enabled; releaseSigningPreflight() { return 0; }; routerChartPackage() { tar czf "$PROJECT_CHARTPATH/demo-21.3.2.tgz" -C "$PROJECT_CHARTPATH" demo; }; routerChartRelease demo auto 21.3.2 "no provenance"' > "$W/o3m" 2>&1; rc=$?
strip "$W/o3m"
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'demo-21.3.2.tgz.prov.* failed' '$W/o3m' && grep -q 'stable/demo-21.3.2.tgz: not attempted, removed' '$W/o3m'" "a provenance file that cannot be moved stops the release before any upload and the package copy is removed (rc=$rc)"

# the AWS session lapses after the first upload: the release returns (it never exits), reports, and cleans the mirror
newrepo; echo 0 > "$W/acc"
run eval "$SIGNED"'; awsTestAPIAccess() { local n; n=$(cat "$W/acc"); echo $((n + 1)) > "$W/acc"; if [[ $n -lt 2 ]]; then echo 0; else echo 1; fi; }; routerChartRelease demo auto 21.3.2 "session lapsed"; echo "after: $?"' > "$W/o3r" 2>&1
strip "$W/o3r"
check "grep -q '^after: 1' '$W/o3r' && [[ -e $B/stable/demo-21.3.2.tgz && ! -e $B/stable/demo-21.3.2.tgz.prov ]] && [[ -e $M/stable/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz && ! -e $M/21/demo-21.3.2.tgz.prov ]] && grep -q 'HALF PUBLISHED' '$W/o3r' && grep -q 'make release CHART=demo VERSION=21.3.3' '$W/o3r'" "an AWS session that lapses after the first upload does not exit the shell: the release returns non-zero, names the half published version, removes the copies that were not uploaded"
# no AWS access at all: nothing is bumped
newrepo
run eval 'awsTestAPIAccess() { echo 1; }; routerChartRelease demo auto 21.3.2 "no access"; echo "after: $?"' > "$W/o3s" 2>&1
strip "$W/o3s"
check "grep -q '^after: 1' '$W/o3s' && grep -q 'no AWS access: nothing bumped' '$W/o3s' && [[ \"\$(sed -n 's/^version: //p' $W/repo/charts/demo/Chart.yaml)\" == 21.3.1 ]] && [[ -z \"\$(G status --porcelain)\" ]]" "no AWS access is seen before anything is bumped: the chart and the tree are untouched"
# SIGTERM during the uploads: the same report, the same cleanup, the shell stops. The put that is in flight when the signal arrives may have landed (the trap runs when aws
# returns): its copy is looked up in the bucket, kept when the bytes are there, removed when they are not
SLOW='n=0; awsS3FileUpload() { n=$((n + 1)); if [[ $n -ge 2 ]]; then if [[ -n "${LAND:-}" ]]; then mkdir -p "$B/$2"; cp "$1" "$B/$2/$(basename "$1")"; openssl dgst -sha256 -binary "$1" | base64 -w0 > "$B/$2/$(basename "$1").sha256"; fi; kill -TERM $BASHPID; sleep 5; fi; return 0; }'
newrepo
LAND= run eval "$SIGNED; $SLOW"'; routerChartRelease demo auto 21.3.2 "terminated"; echo "after: $?"' > "$W/o3t" 2>&1; rc=$?
strip "$W/o3t"
check "grep -q 'interrupted by SIGTERM while demo was being uploaded' '$W/o3t' && ! grep -q '^after:' '$W/o3t' && [[ $rc -eq 143 ]] && [[ -e $M/stable/demo-21.3.2.tgz && ! -e $M/stable/demo-21.3.2.tgz.prov && ! -e $M/21/demo-21.3.2.tgz ]] && grep -q 'stable/demo-21.3.2.tgz.prov: interrupted during its upload, removed from the mirror' '$W/o3t'" "a SIGTERM during the uploads reports and cleans the mirror like a failed upload, then stops with 143 (rc=$rc)"
newrepo
LAND=yes run eval "$SIGNED; $SLOW"'; routerChartRelease demo auto 21.3.2 "terminated, the put landed"; echo "after: $?"' > "$W/o3t2" 2>&1; rc=$?
strip "$W/o3t2"
check "[[ $rc -eq 143 && -e $B/stable/demo-21.3.2.tgz.prov && -e $M/stable/demo-21.3.2.tgz.prov && ! -e $M/21/demo-21.3.2.tgz ]] && grep -q 'stable/demo-21.3.2.tgz.prov: interrupted during its upload, but the bucket holds these very bytes' '$W/o3t2'" "a put that landed while the signal arrived keeps its copy in the mirror (the bucket has the key), the others are removed (rc=$rc)"

# the same signal while the bucket cannot be read to tell: the copy of the put in flight is kept, never removed on a doubt
newrepo
FAKE_S3_HEAD_STATUS=403 LAND= run eval "$SIGNED; $SLOW"'; routerChartRelease demo auto 21.3.2 "terminated, bucket unreadable"; echo "after: $?"' > "$W/o3t3" 2>&1; rc=$?
strip "$W/o3t3"
check "[[ $rc -eq 143 && -e $M/stable/demo-21.3.2.tgz.prov ]] && grep -q 'stable/demo-21.3.2.tgz.prov: interrupted during its upload, the bucket could not be read to tell: kept in the mirror' '$W/o3t3'" "a SIGTERM during a put and a bucket that cannot be read: the copy of the put in flight is kept (rc=$rc)"

# every staging step is checked: a copy into a read-only line directory, a package or provenance file that cannot be moved
newrepo; mkdir -p "$M/21"; chmod 555 "$M/21"
run eval "$NOSTRAY$SIGNED"'; routerChartRelease demo auto 21.3.2 "read-only line directory"' > "$W/o3u" 2>&1; rc=$?
strip "$W/o3u"; chmod 755 "$M/21"
check "[[ $rc -ne 0 && \$(puts) -eq 0 && ! -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'cp .* failed' '$W/o3u'" "a copy into a read-only release-N directory stops the release before any upload and removes the copies (rc=$rc)"
newrepo; mkdir -p "$M/21"; printf 'x' > "$M/21/demo-21.3.2.tgz"; chmod 555 "$M/21"
run eval "$NOSTRAY$SIGNED"'; routerChartPackage() { printf "x" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; echo p > "$PROJECT_CHARTPATH/demo-21.3.2.tgz.prov"; }; routerChartRelease demo auto 21.3.2 "provenance copy refused"' > "$W/o3v" 2>&1; rc=$?
strip "$W/o3v"; chmod 755 "$M/21"
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'cp .*demo-21.3.2.tgz.prov.* failed' '$W/o3v' && [[ -e $M/21/demo-21.3.2.tgz ]]" "the last copy (the line provenance file) that fails stops the release before any upload, the copy that was already there stays (rc=$rc)"
newrepo; mkdir -p "$M/stable"; printf 'other' > "$M/stable/demo-21.3.2.tgz.prov"
run eval "$NOSTRAY$SIGNED"'; routerChartRelease demo auto 21.3.2 "provenance mirror copy with other bytes"' > "$W/o3w" 2>&1; rc=$?
strip "$W/o3w"
check "[[ $rc -ne 0 && \$(puts) -eq 0 && \"\$(cat $M/stable/demo-21.3.2.tgz.prov)\" == other && ! -e $M/stable/demo-21.3.2.tgz ]] && grep -q 'demo-21.3.2.tgz.prov already exists in the mirror with other bytes' '$W/o3w'" "a provenance file already in the mirror with other bytes (key absent from the bucket) stops the release before any upload (rc=$rc)"

# a package mirror copy with other bytes while the key is absent from the bucket: the release stops, nothing is uploaded
newrepo; mkdir -p "$M/stable"; printf 'other' > "$M/stable/demo-21.3.2.tgz"
run eval "$NOSTRAY$SIGNED"'; routerChartRelease demo auto 21.3.2 "package mirror copy with other bytes"' > "$W/o3y" 2>&1; rc=$?
strip "$W/o3y"
check "[[ $rc -ne 0 && \$(puts) -eq 0 && \"\$(cat $M/stable/demo-21.3.2.tgz)\" == other ]] && grep -q 'demo-21.3.2.tgz already exists in the mirror with other bytes' '$W/o3y'" "a package already in the mirror with other bytes (key absent from the bucket) stops the release before any upload (rc=$rc)"
# the line package that cannot be copied (a read-only release-N directory that holds only the provenance copy): stop, nothing is uploaded
newrepo; mkdir -p "$M/21"; printf 'p\n' > "$M/21/demo-21.3.2.tgz.prov"; chmod 555 "$M/21"
run eval "$NOSTRAY$SIGNED"'; routerChartPackage() { printf "x" > "$PROJECT_CHARTPATH/demo-21.3.2.tgz"; echo p > "$PROJECT_CHARTPATH/demo-21.3.2.tgz.prov"; }; routerChartRelease demo auto 21.3.2 "line package copy refused"' > "$W/o3z" 2>&1; rc=$?
strip "$W/o3z"; chmod 755 "$M/21"
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'cp .*21/demo-21.3.2.tgz failed' '$W/o3z'" "the line package that cannot be copied stops the release before any upload (rc=$rc)"

# a package in the mirror with no release commit is a named error on the plain path, not a chart skipped as released
newrepo; mkdir -p "$M/21"; printf 'x' > "$M/21/demo-21.3.2.tgz"
run eval "$SIGNED"'; chartListToRelease() { echo ./demo; }; releaseAllChartsRun 21.3.2 "resume"' > "$W/o3x" 2>&1; rc=$?
strip "$W/o3x"
check "! grep -q 'demo already released as 21.3.2 : skipped' '$W/o3x' && grep -q 'demo: .*21/demo-21.3.2.tgz is in the mirror but the chart has no release commit' '$W/o3x'" "a package in the mirror with no release commit is not skipped as released: it is a named error (signing on)"

# a chart that fails to release (a real release, an object refused) makes the run of every chart end non-zero and names it
newrepo; put stable/demo-21.3.2.tgz "published bytes"
run eval "$SIGNED"'; chartListToRelease() { echo ./demo; }; releaseAllChartsRun 21.3.2 "failed upload"' > "$W/o3l" 2>&1; rc=$?
strip "$W/o3l"
check "[[ $rc -ne 0 ]] && grep -q '1 chart(s) failed : demo' '$W/o3l' && grep -q 'upload of demo-21.3.2.tgz to stable failed' '$W/o3l'" "a chart that fails to release makes the run of every chart end non-zero and names it (rc=$rc)"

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

# 3. the archive upload (awsS3SyncUpload, not publish, which puts index files only) syncs packages first, never replaces one, and no index goes out when a package is refused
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

# 4. make sync-push: no free-for-all any more (the allowlist, the pairs and the checks are tested in tests/release/sync-push.sh); a file that is not a package key is left out
newrepo; mkdir -p "$W/repo/.reposync/stable"; printf '%s' 'local version' > "$W/repo/.reposync/stable/index.yaml"; printf '%s' 'local new' > "$W/repo/.reposync/stable/fresh.txt"
put stable/index.yaml "served version"; put stable/only-remote.tgz "remote only"
RELEASE_CONFIRM_S3_PUSH=yes INTERACTIVE=false run eval 'releaseSigningFingerprint() { echo AAAA; }; routerSyncToS3' > "$W/o10" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ \"\$(cat $B/stable/index.yaml)\" == 'served version' ]] && [[ ! -e $B/stable/fresh.txt ]] && [[ -e $B/stable/only-remote.tgz ]] && ! grep -q 's3 sync' '$W/aws.log' && ! grep -q -e '--delete' '$W/aws.log' && ! grep -q 's3 rm' '$W/aws.log' && ! grep -q 'put-object' '$W/aws.log'" "sync-push never pushes an index or another file (left out, rc!=0), never replaces, deletes or syncs"

# 5. the index that goes out keeps every served version, digest and url (on release-21: the stable index follows its keep-list,
#    tests/release/stable-keep.sh)
base_url() { if [[ -n "${TEST_BASE:-}" ]]; then echo "$TEST_BASE"; else ( source "$W/repo/.tools/config"; echo "$HELM_REPO_BASEURL" ); fi; }
# index_of <repo> <suffix> <chart> <version>...: the index that helm writes for these packages of the mirror (their digests, their urls)
index_of() {
    local repo=$1 suffix=$2 chart=$3 v; shift 3
    echo 'apiVersion: v1'; echo 'entries:'; echo "  $chart:"
    for v in "$@"; do
        echo "  - version: $v"
        echo "    digest: $(sha "$W/repo/.reposync/$repo/$chart-$v$suffix.tgz")"
        echo "    urls: [$(base_url)/$repo/$chart-$v$suffix.tgz]"
    done
}
keys_put() { grep 'put-object' "$W/aws.log" | grep -o -- '--key [^ ]*' | sort | paste -sd' ' -; }
INDEX_SERVED='apiVersion: v1\nentries:\n  demo:\n  - version: 21.0.0\n    digest: aaa\n    urls: [https://example.invalid/21/demo-21.0.0.tgz]\n'
served_index() { mkdir -p "$FAKE_SERVED/21"; printf "$INDEX_SERVED" > "$FAKE_SERVED/21/index.yaml"; }
publish() { mkdir -p "$W/repo/docs/repos/21"; run publishWithStage eval 'HELM_REPO_BASEURL=https://example.invalid; publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36 no'; }
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"; mkdir -p "$W/repo/docs/repos/21"; echo "docs index before" > "$W/repo/docs/repos/21/index.yaml"; G add -A; G commit -q -m idx >/dev/null 2>&1
publish > "$W/o11" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.0.0 is served and missing' '$W/o11' && grep -q 'nothing published' '$W/o11' && ! grep -q 's3 sync\|put-object' '$W/aws.log' && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "a mirror that misses a served version refuses the publish: no upload, the repository index file is unchanged"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.0.0\n    digest: bbb\n    urls: [https://example.invalid/21/demo-21.0.0.tgz]\n' > "$W/new.yaml"
FAKE_HELM_INDEX="$W/new.yaml" publish > "$W/o12" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.0.0 has another digest' '$W/o12' && ! grep -q 's3 sync' '$W/aws.log'" "the same version with another digest is refused"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.0.0\n    digest: aaa\n    urls: [https://evil.invalid/demo-21.0.0.tgz]\n' > "$W/new.yaml"
FAKE_HELM_INDEX="$W/new.yaml" publish > "$W/o13" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.0.0 has other urls' '$W/o13' && ! grep -q 's3 sync' '$W/aws.log'" "the same version and digest with other urls is refused"
newrepo; mkdir -p "$W/repo/.reposync/21" "$W/repo/.reposync/stable" "$W/repo/docs/repos/21"; echo "docs index before" > "$W/repo/docs/repos/21/index.yaml"
printf '%s' 'served pkg' > "$W/repo/.reposync/21/demo-21.0.0.tgz"
printf '%s' 'new pkg' > "$W/repo/.reposync/21/demo-21.0.1.tgz"; printf '%s' 'new prov' > "$W/repo/.reposync/21/demo-21.0.1.tgz.prov"
printf '%s' 'new pkg' > "$W/repo/.reposync/stable/demo-21.0.1.tgz"; printf '%s' 'new prov' > "$W/repo/.reposync/stable/demo-21.0.1.tgz.prov"
put 21/demo-21.0.1.tgz 'new pkg'; put 21/demo-21.0.1.tgz.prov 'new prov'; put stable/demo-21.0.1.tgz 'new pkg'; put stable/demo-21.0.1.tgz.prov 'new prov'
mkdir -p "$FAKE_SERVED/21"; TEST_BASE=https://example.invalid index_of 21 '' demo 21.0.0 > "$FAKE_SERVED/21/index.yaml"
TEST_BASE=https://example.invalid index_of 21 '' demo 21.0.0 21.0.1 > "$W/new-244.yaml"
FAKE_HELM_INDEX="$W/new-244.yaml" publish > "$W/o14" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'version: 21.0.1' '$W/repo/docs/repos/21/index.yaml' && grep -q 'push' '$W/push.log'" "an index that keeps what is served and adds a version goes out (rc=$rc)"
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"
INDEX_ALLOW_REMOVE="demo-21.0.0" publish > "$W/o15" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'removed on purpose: demo-21.0.0' '$W/o15' && G log -1 --format=%B | grepq -q 'Versions removed on purpose (INDEX_ALLOW_REMOVE): demo-21.0.0'" "INDEX_ALLOW_REMOVE with the named version lets that version go, says so and names it in the index commit message"
newrepo; served_index; mkdir -p "$W/repo/.reposync/21"
INDEX_ALLOW_REMOVE="demo-9.9.9" publish > "$W/o16" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.0.0 is served and missing' '$W/o16'" "INDEX_ALLOW_REMOVE naming another version does not help"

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
# 7. HP1 v3: a publish creates no object of a package. Before the first index goes out, every version that the new index adds must be complete on the
#    bucket: its package and .prov, in its repository and in the other repository of its pair, identical (SHA-256) to the mirror. 0, 1, 2 or 3 of the
#    four objects, another byte or an unreadable SHA-256 refuse it, with no put and no index touched; the four present and identical pass.
# the served 21 index lists demo-21.3.0; the mirror holds demo-21.3.0 (served) and demo-21.3.1 (entering), the stable pair of 21.3.1 too
index_setup() {
    mkdir -p "$FAKE_SERVED/21" "$W/repo/.reposync/21" "$W/repo/.reposync/stable" "$W/repo/docs/repos/21"
    echo "docs index before" > "$W/repo/docs/repos/21/index.yaml"
    printf '%s' 'served pkg' > "$W/repo/.reposync/21/demo-21.3.0.tgz"
    printf '%s' 'entering pkg' > "$W/repo/.reposync/21/demo-21.3.1.tgz"; printf '%s' 'entering prov' > "$W/repo/.reposync/21/demo-21.3.1.tgz.prov"
    printf '%s' 'entering pkg' > "$W/repo/.reposync/stable/demo-21.3.1.tgz"; printf '%s' 'entering prov' > "$W/repo/.reposync/stable/demo-21.3.1.tgz.prov"
    index_of 21 '' demo 21.3.0 > "$FAKE_SERVED/21/index.yaml"
    index_of 21 '' demo 21.3.0 21.3.1 > "$W/gen21.yaml"
    export FAKE_HELM_INDEX_21="$W/gen21.yaml"
}
newrepo; index_setup
run publishWithStage publishEnteringCheck 21 > "$W/e0" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.3.1 is not a complete identical pair on the bucket (0 of 4' '$W/e0' && grep -q 'Release it again at a new version' '$W/e0' && [[ \$(puts) -eq 0 ]] && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "0 of the four objects on the bucket: refused, nothing put, no index touched (rc=$rc)"
put 21/demo-21.3.1.tgz 'entering pkg'
run publishWithStage publishEnteringCheck 21 > "$W/e1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q '(1 of 4' '$W/e1' && grep -q 'stable/demo-21.3.1.tgz:absent' '$W/e1' && [[ \$(puts) -eq 0 ]]" "1 of the four present (the package in its line): refused, nothing put (rc=$rc)"
put 21/demo-21.3.1.tgz.prov 'entering prov'
run publishWithStage publishEnteringCheck 21 > "$W/e2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q '(2 of 4' '$W/e2' && [[ \$(puts) -eq 0 ]]" "2 of the four present (the line pair only): refused, nothing put (rc=$rc)"
put stable/demo-21.3.1.tgz 'entering pkg'
run publishWithStage publishEnteringCheck 21 > "$W/e3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q '(3 of 4' '$W/e3' && grep -q 'stable/demo-21.3.1.tgz.prov:absent' '$W/e3' && [[ \$(puts) -eq 0 ]]" "3 of the four present: refused, nothing put (rc=$rc)"
put stable/demo-21.3.1.tgz.prov 'entering prov'
run publishWithStage publishEnteringCheck 21 > "$W/e4" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'is complete on the bucket' '$W/e4' && [[ \$(puts) -eq 0 ]]" "the four present and identical: the version passes, nothing put (rc=$rc)"
put stable/demo-21.3.1.tgz 'entering pkg!'
run publishWithStage publishEnteringCheck 21 > "$W/e5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'stable/demo-21.3.1.tgz:other-bytes' '$W/e5' && [[ \$(puts) -eq 0 ]]" "four present with one object of other bytes: refused, nothing replaced (rc=$rc)"
put stable/demo-21.3.1.tgz 'entering pkg'
FAKE_S3_HEAD_STATUS=403 run publishWithStage publishEnteringCheck 21 > "$W/e6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q ':unknown' '$W/e6' && [[ \$(puts) -eq 0 ]]" "a SHA-256 that cannot be read (a 403 on head): refused, nothing put (rc=$rc)"
run publishWithStage publishEnteringCheck 21 > "$W/e7" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(puts) -eq 0 ]]" "the same four objects again pass (the state of the bucket was restored by the test, not by the check) (rc=$rc)"

# 7b. HP1 v3, end to end: a publish of a new version puts the index only, one object, and no package
newrepo; index_setup
put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
run publishWithStage eval 'publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36 no' > "$W/pub21" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(keys_put)\" == '--key 21/index.yaml' ]] && [[ \$(puts) -eq 1 ]] && grep -q 'version: 21.3.1' '$W/repo/docs/repos/21/index.yaml'" "a publish of a new version puts one object, 21/index.yaml, and the docs copy is the checked index (rc=$rc)"

# 7c. HP1 v3, noschema (frozen): no version may enter it, whatever the bucket holds (S2); with nothing entering, the check passes
newrepo; mkdir -p "$FAKE_SERVED/noschema" "$W/repo/.reposync/noschema"
printf '%s' 'legacy old' > "$W/repo/.reposync/noschema/legacy-18.11.71-noschema.tgz"
index_of noschema -noschema legacy 18.11.71 > "$FAKE_SERVED/noschema/index.yaml"
index_of noschema -noschema legacy 18.11.71 > "$W/gen-noschema.yaml"; export FAKE_HELM_INDEX_noschema="$W/gen-noschema.yaml"
run publishWithStage publishEnteringCheck noschema > "$W/n0" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(puts) -eq 0 ]]" "a frozen repository with nothing entering passes, nothing put (rc=$rc)"
printf '%s' 'legacy new' > "$W/repo/.reposync/noschema/legacy-18.11.72-noschema.tgz"
index_of noschema -noschema legacy 18.11.71 18.11.72 > "$W/gen-noschema.yaml"
run publishWithStage publishEnteringCheck noschema > "$W/n1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'legacy-18.11.72 would enter noschema, which is frozen' '$W/n1' && [[ \$(puts) -eq 0 ]]" "an entering noschema version is refused when the bucket has nothing (rc=$rc)"
put noschema/legacy-18.11.72-noschema.tgz 'legacy new'
run publishWithStage publishEnteringCheck noschema > "$W/n2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'would enter noschema, which is frozen' '$W/n2' && [[ \$(puts) -eq 0 ]]" "an entering noschema version is refused even when its .tgz is identical on the bucket (S2) (rc=$rc)"

# 7d. HP1 v3 (MF1): the entering set is the one of the generated index, and the packages it names are the mirror's own files
newrepo; index_setup; mkdir -p "$W/repo/.reposync/21/sub"; printf '%s' 'evil' > "$W/repo/.reposync/21/sub/evil-21.3.9.tgz"
run publishWithStage publishEnteringCheck 21 > "$W/d1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'below the top level' '$W/d1' && [[ \$(puts) -eq 0 ]]" "a package below the top of the mirror is refused, nothing put (rc=$rc)"
newrepo; index_setup; mv "$W/repo/.reposync/21" "$W/elsewhere21"; ln -s "$W/elsewhere21" "$W/repo/.reposync/21"
run publishWithStage publishEnteringCheck 21 > "$W/d2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'symbolic link' '$W/d2' && [[ \$(puts) -eq 0 ]]" "a symbolic link as the mirror directory is refused, nothing put (rc=$rc)"
newrepo; index_setup; mkdir -p "$W/repo/.reposync/21/sub"; chmod 000 "$W/repo/.reposync/21/sub"
run publishWithStage publishEnteringCheck 21 > "$W/d3" 2>&1; rc=$?
chmod 700 "$W/repo/.reposync/21/sub"
check "[[ $rc -ne 0 ]] && grep -q 'cannot search' '$W/d3' && [[ \$(puts) -eq 0 ]]" "a subdirectory that cannot be read stops the check (find's status is read), nothing put (rc=$rc)"
newrepo; index_setup
{ index_of 21 '' demo 21.3.0; echo '  evil:'; echo '  - version: 21.3.1'; echo "    digest: $(sha "$W/repo/.reposync/21/demo-21.3.1.tgz")"; echo "    urls: [$(base_url)/21/demo-21.3.1.tgz]"; } > "$W/gen-evil.yaml"
FAKE_HELM_INDEX_21="$W/gen-evil.yaml" run publishWithStage publishEnteringCheck 21 > "$W/d4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'its url is not' '$W/d4' && [[ \$(puts) -eq 0 ]]" "an entry whose chart name differs from its file name is refused, nothing put (rc=$rc)"
newrepo; index_setup
index_of 21 '' demo 21.3.0 21.3.1 > "$W/gen-digest.yaml"; python3 -I -c 'import sys; p=sys.argv[1]; t=open(p).read(); i=t.rfind("digest: "); j=t.index(chr(10), i); open(p, "w").write(t[:i] + "digest: 0000" + t[j:])' "$W/gen-digest.yaml"
FAKE_HELM_INDEX_21="$W/gen-digest.yaml" run publishWithStage publishEnteringCheck 21 > "$W/d5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'not the SHA-256 of the mirror file' '$W/d5' && [[ \$(puts) -eq 0 ]]" "a digest in the index that is not the SHA-256 of the mirror file is refused, nothing put (rc=$rc)"
newrepo; index_setup; ln -s "$W/repo/charts/demo/Chart.yaml" "$W/repo/.reposync/21/link-21.3.2.tgz"
run publishWithStage publishEnteringCheck 21 > "$W/d6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'not a regular file' '$W/d6' && [[ \$(puts) -eq 0 ]]" "a symbolic link named like a package at the top of the mirror is refused, nothing put (rc=$rc)"

# 7e. HP1 v3 (MF2): the stable and the line copies of a pair are the same bytes; each one matches its own bucket key, so only the comparison refuses
newrepo; index_setup
printf '%s' 'other line pkg' > "$W/repo/.reposync/21/demo-21.3.1.tgz"; index_of 21 '' demo 21.3.0 21.3.1 > "$W/gen21.yaml"
put 21/demo-21.3.1.tgz 'other line pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
run publishWithStage publishEnteringCheck 21 > "$W/m1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'local copies of demo-21.3.1 in 21 and stable differ' '$W/m1' && [[ \$(puts) -eq 0 ]]" "two local copies that differ, each identical to its own key: refused, nothing put (rc=$rc)"

# 7f. HP1 v3 (MF3): a publish puts exactly index.yaml and artifacthub-repo.yml, one object each, whatever else the mirror holds
newrepo; index_setup
put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
printf 'repositoryID: demo\n' > "$W/repo/.reposync/21/artifacthub-repo.yml"
printf 'x' > "$W/repo/.reposync/21/demo-21.3.1.tgz.sig"; printf 'x' > "$W/repo/.reposync/21/X.TGZ"
mkdir -p "$W/repo/.reposync/21/sub" "$W/repo/.reposync/21/.claude/.cc-writes"; printf 'x' > "$W/repo/.reposync/21/sub/file.txt"
ln -s "$W/repo/charts/demo/Chart.yaml" "$W/repo/.reposync/21/link.txt"
run publishWithStage eval 'publishEnteringCheck 21 && awsS3PublishIndexUpload "$PUBLISH_STAGE/21/out" 21' > "$W/f1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(keys_put)\" == '--key 21/artifacthub-repo.yml --key 21/index.yaml' ]] && [[ \$(puts) -eq 2 ]] && ! grep -q 's3 sync' '$W/aws.log'" "only index.yaml and artifacthub-repo.yml are put: no sync, nothing else of the mirror (rc=$rc)"
newrepo; index_setup
put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
rm -f "$W/repo/.reposync/21/artifacthub-repo.yml"; ln -s "$W/repo/charts/demo/Chart.yaml" "$W/repo/.reposync/21/artifacthub-repo.yml"
run publishWithStage publishEnteringCheck 21 > "$W/f2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'artifacthub-repo.yml is not a regular file' '$W/f2' && [[ \$(puts) -eq 0 ]]" "a symbolic link named artifacthub-repo.yml is refused, nothing put (rc=$rc)"

# HP1 v3, security review mutants: a version of the index whose package is missing from the mirror is refused (M21); a line version without its local .prov is
# refused (M11: only the frozen noschema repository may lack one); a served index that is a list, not a mapping (M09), and a 20.x package in the
# 21 mirror (M18: asserted by its refusal, not only by its message) refuse the publish, with no put and no index touched
newrepo; index_setup; rm -f "$W/repo/.reposync/21/demo-21.3.1.tgz"
run publishWithStage publishEnteringCheck 21 > "$W/g1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.3.1.tgz: cannot be read in the mirror' '$W/g1' && [[ \$(puts) -eq 0 ]]" "M21: a version of the index whose package is missing from the mirror is refused, nothing put (rc=$rc)"
newrepo; index_setup; put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'; rm -f "$W/repo/.reposync/21/demo-21.3.1.tgz.prov"
run publishWithStage publishEnteringCheck 21 > "$W/g2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.3.1.tgz.prov:not-in-mirror' '$W/g2' && [[ \$(puts) -eq 0 ]]" "M11: a line version without its local .prov is refused, nothing put (rc=$rc)"
newrepo; index_setup; printf -- '- a\n- b\n' > "$FAKE_SERVED/21/index.yaml"
run publishWithStage publishEnteringCheck 21 > "$W/g3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ \$(puts) -eq 0 ]] && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "M09: a served index answered with a list, not a mapping, refuses the publish, nothing put (rc=$rc)"
newrepo; index_setup; printf '%s' 'twenty' > "$W/repo/.reposync/21/demo-20.1.1.tgz"; index_of 21 '' demo 21.3.0 21.3.1 20.1.1 > "$W/gen21.yaml"
# FU-a (M18): the 21.3.1 pair and the 20.1.1 pair are both complete on the bucket and in the mirror: only the 20.x refusal can stop the publish
put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
printf '%s' 'twenty prov' > "$W/repo/.reposync/21/demo-20.1.1.tgz.prov"; printf '%s' 'twenty' > "$W/repo/.reposync/stable/demo-20.1.1.tgz"; printf '%s' 'twenty prov' > "$W/repo/.reposync/stable/demo-20.1.1.tgz.prov"
put 21/demo-20.1.1.tgz 'twenty'; put 21/demo-20.1.1.tgz.prov 'twenty prov'; put stable/demo-20.1.1.tgz 'twenty'; put stable/demo-20.1.1.tgz.prov 'twenty prov'
run publishWithStage publishEnteringCheck 21 > "$W/g4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-20.1.1 cannot be in 21' '$W/g4' && ! grep -q 'is not a complete identical pair' '$W/g4' && [[ \$(puts) -eq 0 ]] && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "M18: a 20.x package in the 21 mirror is refused and nothing is put (rc=$rc)"

# FU2 (J41): the put of the index fails (a put-object the fake bucket refuses): the refresh stops there, with no commit, no merge and no push
newrepo; index_setup
put 21/demo-21.3.1.tgz 'entering pkg'; put 21/demo-21.3.1.tgz.prov 'entering prov'
put stable/demo-21.3.1.tgz 'entering pkg'; put stable/demo-21.3.1.tgz.prov 'entering prov'
head0=$(G rev-parse HEAD)
FAKE_S3_PUT_FAIL=21/index.yaml run publishWithStage eval 'publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36' > "$W/j41" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == '$head0' && ! -s '$W/push.log' ]] && grep -q 'index.yaml not written' '$W/j41'" "FU2 J41: a failed index put stops the refresh: non-zero, no commit, no merge, no push (rc=$rc)"

# FU2 (N11): helm writes an index and then fails: its status is checked. The publish check refuses it; the archive path stops before its copy and its sync
newrepo; index_setup
FAKE_HELM_FAIL=1 run publishWithStage publishEnteringCheck 21 > "$W/n11a" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'helm cannot index the staged packages of 21' '$W/n11a' && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "FU2 N11: a helm that fails after it wrote its index refuses the publish check, nothing put (rc=$rc)"
newrepo; index_setup
FAKE_HELM_FAIL=1 run doHelmrepositoryRefresh release-21 21 "https://example.invalid" Archive 37 no > "$W/n11b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && ! grep -q 's3 sync' '$W/aws.log' && grep -q 'helm cannot index' '$W/n11b' && [[ \"\$(cat $W/repo/docs/repos/21/index.yaml)\" == 'docs index before' ]]" "FU2 N11: the archive path stops when helm fails: no copy of the index, no sync (rc=$rc)"

# FU2 (N16): publishSubAllowed refuses each name that is not a repository of a publish with a non-zero return (the message alone would not stop a publish)
newrepo
run publishSubAllowed 22 > "$W/n16a" 2>&1; r1=$?
run publishSubAllowed "" > "$W/n16b" 2>&1; r2=$?
run eval 'HELM_REPO_SUBDEV=""; publishSubAllowed devel' > "$W/n16c" 2>&1; r3=$?
run publishSubAllowed devel > "$W/n16d" 2>&1; r4=$?
run publishSubAllowed noschema > "$W/n16e" 2>&1; r5=$?
check "[[ $r1 -ne 0 && $r2 -ne 0 && $r3 -ne 0 && $r4 -eq 0 && $r5 -eq 0 ]] && grep -q 'is not a repository of a publish' '$W/n16a' && grep -q 'is not a repository of a publish' '$W/n16b' && grep -q 'HELM_REPO_SUBDEV must be devel' '$W/n16c'" "FU2 N16: publishSubAllowed refuses an unknown name, the empty name and another HELM_REPO_SUBDEV; devel and noschema pass (rc $r1 $r2 $r3 $r4 $r5)"

# HP1 v3 (S4): HELM_REPO_SUBDEV must be devel: an empty value or another repository would change the rule of the devel publish
newrepo; index_setup
run eval 'HELM_REPO_SUBDEV=""; publishWithStage publishEnteringCheck devel' > "$W/s4" 2>&1; rc=$?
check "[[ $rc -ne 0 && \$(puts) -eq 0 ]] && grep -q 'HELM_REPO_SUBDEV must be devel' '$W/s4'" "S4: an empty HELM_REPO_SUBDEV refuses the publish, nothing put (rc=$rc)"

check "! grep 's3 cp' '$W/aws-all.log' | grepq -q -e '\.tgz' -e '\.prov'" "no scenario ever sent a package or a provenance file through s3 cp"
check "[[ -z \"\$(grep 's3api put-object' '$W/aws-all.log' | grep -v -e '--if-none-match' | grep -v -e 'index.yaml' -e 'artifacthub-repo.yml')\" ]]" "every other put-object carried If-None-Match: only the index files are overwritten, by key"
echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
