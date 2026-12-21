#!/usr/bin/env bash
# Tests (real git in a throw-away repository, fake aws and helm, no network) of RETIRED_CHARTS (.tools/config, D23): a retired chart stays in
# the repository but no release selects it: release-charts and release-oneshot (chartListToRelease, with and without RELEASE_ALL), changed-charts,
# an explicit release of that chart. Matching is by exact name. The value is assigned in .tools/config, so the environment cannot change it.
# Isolated from the workstation like the other tests of this directory (temporary HOME and GNUPGHOME, AWS_* unset, fake aws, helm, gpg, git).
# Usage: tests/release/retired-charts.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
export FIXTURE_REMOTES=yes
export FIXTURE_INDEX=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT

# a third chart "old", changed after the tag, so that it is selected unless it is retired
setup() {
  mkrepo
  cp -r "$W/repo/charts/other" "$W/repo/charts/old"
  sed -i 's/^name: other/name: old/' "$W/repo/charts/old/Chart.yaml"
  cp "$W/repo/charts/old/README.md" "$W/repo/docs/charts/old.md"
  G add -A && G commit -q -m "add old" && G tag 21.3.1
  for c in demo other old; do echo "changed: yes" >> "$W/repo/charts/$c/values.yaml"; done
  G add -A && G commit -q -m "change every chart"
  reset_logs
}
set_retired() { sed -i "s/^RETIRED_CHARTS=.*/RETIRED_CHARTS=\"$1\"/" "$W/repo/.tools/config"; G commit -q -am "retired: $1" 2>/dev/null || [[ -z "$(G status --porcelain -- .tools/config)" ]] || { echo "FAIL set_retired: .tools/config was not committed"; exit 1; }; }   # committed: the release gates read the committed config
names() { tr -d ' ' | sed 's#^\./##' | sort | tr '\n' ' '; }

# 0. the real config retires example-chaos and nothing else
check "[[ \$(grep -c '^RETIRED_CHARTS=' '$ROOT/.tools/config') -eq 1 ]] && grep -q '^RETIRED_CHARTS=\"example-chaos\"\$' '$ROOT/.tools/config'" "the repository config retires example-chaos"
check "! grep -q 'RETIRED_CHARTS:-' '$ROOT/.tools/config' && ! grep -q '\\\$' <(grep '^RETIRED_CHARTS=' '$ROOT/.tools/config')" "the value is assigned, never taken from the environment, and holds no dollar sign (the Makefile includes the file)"

# 1. nothing retired: every changed chart is selected
setup; set_retired ""
check "[[ \"\$(run chartListToRelease | names)\" == 'demo old other ' ]]" "no retired chart: the three changed charts are selected ($(run chartListToRelease | names))"

# 2. old retired: never selected, in any mode
set_retired "old"
check "[[ \"\$(run chartListToRelease | names)\" == 'demo other ' ]]" "changed charts: the retired chart is left out ($(run chartListToRelease | names))"
check "[[ \"\$(RELEASE_ALL=true run chartListToRelease | names)\" == 'demo other ' ]]" "RELEASE_ALL=true: the retired chart is still left out ($(RELEASE_ALL=true run chartListToRelease | names))"
check "[[ \"\$(RELEASE_CHANGED_ONLY=false run chartListToRelease | names)\" == 'demo other ' ]]" "RELEASE_CHANGED_ONLY=false: the retired chart is still left out"
check "[[ \"\$(run chartListChanged | names)\" == 'demo other ' ]]" "changed-charts list: the retired chart is left out"
run routerListChanged > "$W/out-changed" 2>&1
check "grep -q 'retired charts left out: old' '$W/out-changed' && ! grep -q '^ *\\.\\?/\\?old\$' '$W/out-changed'" "changed-charts prints which charts are retired and does not list the retired one"
check "[[ \"\$(run chartList | names)\" == 'demo old other ' ]]" "chartList (lint, test, package of every chart) still sees the retired chart"

# 3. an explicit release of the retired chart is refused before anything is touched
reset_logs
run routerChartRelease old auto 21.3.2 "no" > "$W/out-explicit" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'old is retired' '$W/out-explicit'" "an explicit release of the retired chart fails and says why (rc=$rc)"
check "grep -q '^version: 21.3.1' '$W/repo/charts/old/Chart.yaml' && [[ \$(calls '$W/aws.log') -eq 0 && \$(calls '$W/helm.log') -eq 0 ]]" "nothing is bumped, packaged nor uploaded for it"

# 4. a release of all the selected charts leaves the retired one alone, and still releases the others
reset_logs
VERSION=21.3.2 DESC=test run routerReleaseChartsOnly > "$W/out-all" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '^version: 21.3.2' '$W/repo/charts/demo/Chart.yaml' && grep -q '^version: 21.3.2' '$W/repo/charts/other/Chart.yaml'" "release-charts bumps the two other charts to 21.3.2 (rc=$rc)"
check "grep -q '^version: 21.3.1' '$W/repo/charts/old/Chart.yaml' && [[ -z \"\$(G log --format=%h 21.3.1..HEAD -- charts/old/Chart.yaml charts/old/README.md)\" ]]" "release-charts leaves the retired chart at 21.3.1, no commit touches its Chart.yaml or README"
check "! grep -q 'old-21.3' '$W/aws.log' && ! grep -q '^helm package old' '$W/helm.log'" "no package of the retired chart is built or uploaded"

# 5. exact name only: a similar name or a glob retires nothing else
setup; set_retired "ol *"
check "[[ \"\$(run chartListToRelease | names)\" == 'demo old other ' ]]" "\"ol\" and \"*\" retire nothing: exact names only"
set_retired "demo  other"
check "[[ \"\$(run chartListToRelease | names)\" == 'old ' ]]" "several names, extra spaces: demo and other retired, old selected"

# 6. the environment cannot change the value: the config is sourced after it
setup
check "[[ \"\$(RETIRED_CHARTS='' run bash -c 'echo \"\$RETIRED_CHARTS\"')\" == 'example-chaos' ]]" "RETIRED_CHARTS exported empty is overwritten by the config"

# 7. release-verify: the retired chart is not expected in a new release
mkdir -p "$W/v/.tools" "$W/v/charts/demo" "$W/v/charts/old"
cp "$ROOT/.tools/config" "$W/v/.tools/config"; sed -i 's/^RETIRED_CHARTS=.*/RETIRED_CHARTS="old"/' "$W/v/.tools/config"
touch "$W/v/charts/demo/Chart.yaml" "$W/v/charts/old/Chart.yaml"
snippet=$(awk '/^CHARTS=\("\$@"\)/ {p=1} p {print} p && /^fi$/ {exit}' "$ROOT/.tools/release-verify.sh")
check "[[ -n \"\$snippet\" ]] && grep -q RETIRED_CHARTS <<<\"\$snippet\"" "the chart selection of release-verify.sh reads RETIRED_CHARTS"
sel=$(cd "$W/v" && bash -c "set -- ; $snippet; echo \"CHARTS=\${CHARTS[*]}\"" 2>&1)
check "grep -q '^CHARTS=demo\$' <<<\"\$sel\" && grep -q 'old is retired' <<<\"\$sel\"" "release-verify.sh default list holds demo, not the retired chart ($(tr '\n' '|' <<<"$sel"))"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
