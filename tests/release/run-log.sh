#!/usr/bin/env bash
# Tests (real cli and cli-s3, fake bucket, fake aws, curl and helm, no network) of the run log of a release: one line per step and per
# uploaded object, outside the working copy, created by the tool (never inherited), private, and free of command arguments.
# Isolation as in the other release tests: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files /dev/null. Usage: tests/release/run-log.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
export FIXTURE_REMOTES=yes
export FIXTURE_INDEX=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
export FAKE_CURL_LOG="$W/curl.log"; : > "$FAKE_CURL_LOG"
mkdir -p "$W/tmp"
logs() { find "$W/tmp" -maxdepth 1 -name 'sx-release-*.log' | sort; }

# 1. a release of one chart writes its run log in TMPDIR and prints the time per step
mkrepo; reset_logs
TMPDIR="$W/tmp" run routerChartRelease demo auto 21.3.2 "first" > "$W/o1" 2>&1; rc=$?
L=$(logs | head -1)
check "[[ $rc -eq 0 && \$(logs | wc -l) -eq 1 ]]" "a release of one chart creates one run log in TMPDIR (rc=$rc)"
check "grep -q 'run log: $L' '$W/o1' && grep -q 'time per step' '$W/o1'" "the release names its run log and prints the time per step"
for step in guard bump-pins commit dependency-refresh package package-total 'aws s3 ls' 'aws s3api put-object'; do
  check "awk -F'\t' -v s='$step' '\$2 == \"demo\" && \$3 == s && \$4 ~ /^[0-9]+\$/ && \$5 == \"0\"' '$L' | grepq -q ." "the run log has the step '$step' of demo, with a duration and its status 0"
done
check "awk -F'\t' '\$2 == \"demo\" && \$3 == \"aws s3api head-object\" && \$5 != \"0\"' '$L' | grepq -q ." "a head-object of an object that does not exist yet is logged with its real, non-zero status"
check "[[ \$(awk -F'\t' '\$3 == \"object\" && \$5 == \"created\"' '$L' | wc -l) -eq 2 ]] && grep -q \$'\tcreated\tstable/demo-21.3.2.tgz\$' '$L' && grep -q \$'\tcreated\t21/demo-21.3.2.tgz\$' '$L'" "each uploaded object has one line with its outcome (created) and its key"
check "[[ \$(stat -c %a '$L') == 600 ]]" "the run log is private (0600)"
check "! grep -qE -- '--bucket|--body|--profile|--passphrase|first' '$L'" "the run log holds no argument of a command and not the description"
check "[[ -z \"\$(G status --porcelain)\" ]] && ! find '$W/repo' -name 'sx-release-*' | grepq -q ." "the working copy is clean after the release: the run log is not in it"

# 2. the same object published again is logged as kept-identical, another one with other bytes as refused
reset_logs; rm -f "$W/tmp"/sx-release-*.log
TMPDIR="$W/tmp" run awsS3FileUpload "$W/repo/.reposync/stable/demo-21.3.2.tgz" stable > "$W/o2" 2>&1
check "[[ \$(logs | wc -l) -eq 0 ]]" "an upload outside a release writes no run log"
P1="$W/repo/.reposync/stable/demo-21.3.2.tgz" P2="$W/demo-21.3.2.tgz" TMPDIR="$W/tmp" run eval 'releaseLogInit probe; awsS3FileUpload "$P1" stable; printf x > "$P2"; awsS3FileUpload "$P2" stable' > "$W/o2b" 2>&1
L=$(logs | head -1)
check "grep -q \$'\tkept-identical\tstable/demo-21.3.2.tgz\$' '$L' && grep -q \$'\trefused-differ\tstable/demo-21.3.2.tgz\$' '$L'" "an identical object is logged kept-identical, an object with other bytes refused-differ"

# 3. a run log is never inherited: a path given in the environment is ignored, even inside the working copy
mkrepo; reset_logs; rm -f "$W/tmp"/sx-release-*.log
RELEASE_LOG="$W/repo/planted.log" TMPDIR="$W/tmp" run routerChartRelease demo auto 21.3.2 "second" > "$W/o3" 2>&1; rc=$?
check "[[ $rc -eq 0 && ! -e '$W/repo/planted.log' && \$(logs | wc -l) -eq 1 ]]" "RELEASE_LOG from the environment is ignored, the tool opens its own (rc=$rc)"

# 4. a TMPDIR inside the working copy: no run log, the release goes on and stays clean
mkrepo; reset_logs; mkdir -p "$W/repo/.reposync/tmp"
TMPDIR="$W/repo/.reposync/tmp" run routerChartRelease demo auto 21.3.2 "third" > "$W/o4" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! find '$W/repo' -name 'sx-release-*' | grepq -q . && ! grep -q 'run log:' '$W/o4'" "a TMPDIR inside the working copy disables the run log, the release still goes through (rc=$rc)"

# 5. a multi-chart release has one run log and one summary for the whole run
mkrepo; reset_logs; rm -f "$W/tmp"/sx-release-*.log
# the run of several charts, as release-charts makes it: no single-chart close (the cli clears RELEASE_BATCH_RUN when it is loaded)
batch_all() { local RELEASE_BATCH_RUN=1; releaseAllCharts "$@"; }
RELEASE_ALL=true TMPDIR="$W/tmp" run batch_all 21.3.2 "all" > "$W/o5" 2>&1; rc=$?
L=$(logs | head -1)
check "[[ $rc -eq 0 && \$(logs | wc -l) -eq 1 && \$(grep -c 'time per step' '$W/o5') -eq 1 ]]" "a multi-chart release writes one run log and one summary (rc=$rc)"
check "awk -F'\t' '\$3 == \"commit\"' '$L' | cut -f2 | sort -u | tr '\n' ' ' | grepq -qx 'demo other '" "the run log names the chart of each step"
check "awk -F'\t' '\$2 == \"-\" && \$3 == \"repo-update\"' '$L' | grepq -q ." "the helm repo update of the run is logged once, outside any chart"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
