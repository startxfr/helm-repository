#!/usr/bin/env bash
# Tests (real git in a throw-away repository, fake aws and helm, a served index that is a local directory, no network) of a batch released by WAVES:
# `make release-charts GROUP=all|core|cluster|example|chaos VERSION=V` releases the lowest wave that is not released yet, each chart one version above its highest
# dependency of the same batch and at V when it has none (a pin is strictly below the version of its chart and resolves on the published index, ADR-0006), skips what is
# released, prints what waits; the owner publishes and runs it again; make release-close accepts exactly the computed set and writes its highest version. The charts have the
# REAL dependency shapes: core unifai -> project; a cluster chain cluster-3scale -> cluster-redis -> cluster-rbac; the chaos umbrella over its chaos-* charts; a link
# between groups, example-catalog -> cluster-redis; and independent charts that sit at V beside core. Usage: tests/release/groups.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
names() { tr -d ' ' | sed 's#^\./##' | sort | tr '\n' ' '; }
version_of() { sed -n 's/^version: *//p' "$W/repo/charts/$1/Chart.yaml" | head -1; }
pin_of() { awk -v dep="$2" '$1 == "-" && $2 == "name:" && $3 == dep {f=1} f && $1 == "version:" {print $2; exit}' "$W/repo/charts/$1/Chart.yaml"; }
RS() { python3 -I "$W/repo/.tools/release-status.py" "$W/repo" "$@"; }
BASEURL="https://$(sed -n 's/^HELM_REPO_AWSBUCKET="\(.*\)"/\1/p' "$ROOT/.tools/config").s3.$(sed -n 's/^HELM_REPO_AWSDC="\(.*\)"/\1/p' "$ROOT/.tools/config").amazonaws.com"

# the charts, with the dependencies they have in the real tree; all changed since the tag 21.3.1; the committed index lists every chart at 21.3.1
CHARTS="project unifai cluster-rbac cluster-redis cluster-3scale cluster-solo example-catalog chaos chaos-a chaos-b"
setup() {
  mkrepo
  cp "$ROOT/.tools/release-status.py" "$W/repo/.tools/"
  # bump-pins reads the served index from a local file: the same Chart.yaml and the same URL as in production, only the download is replaced
  mv "$W/repo/.tools/bump-pins.py" "$W/repo/.tools/bump-pins-real.py"
  printf '#!/usr/bin/env python3\nimport os, sys\nreal = os.path.join(os.path.dirname(os.path.abspath(__file__)), "bump-pins-real.py")\nos.execv(sys.executable, [sys.executable, "-I", real] + sys.argv[1:] + ["--index", "%s/21=%s/served/21/index.yaml"])\n' "$BASEURL" "$W" > "$W/repo/.tools/bump-pins.py"
  rm -rf "$W/served"; mkdir -p "$W/served/21" "$W/repo/docs/repos/21"
  rm -rf "$FAKE_S3_DIR"; mkdir -p "$FAKE_S3_DIR/sx-helm-repository-prod"   # the bucket of a batch is empty: an object of an earlier case would be refused (a published object is never replaced)
  G rm -q -r charts/demo charts/other docs/charts/demo.md docs/charts/other.md 2>/dev/null
  mkdir -p "$W/repo/docs/charts"
  local c d idx='apiVersion: v1\nentries:\n'
  declare -A DEPS=([unifai]=project [cluster-redis]=cluster-rbac [cluster-3scale]=cluster-redis [example-catalog]=cluster-redis [chaos]="chaos-a chaos-b")
  for c in $CHARTS; do
    mkdir -p "$W/repo/charts/$c/templates"
    printf 'apiVersion: v2\nname: %s\ndescription: test\ntype: application\nversion: 21.3.1\nappVersion: "1"\n' "$c" > "$W/repo/charts/$c/Chart.yaml"
    if [[ -n "${DEPS[$c]:-}" ]]; then
      printf 'dependencies:\n' >> "$W/repo/charts/$c/Chart.yaml"
      for d in ${DEPS[$c]}; do printf '  - name: %s\n    version: 21.3.1\n    repository: %s/21\n' "$d" "$BASEURL" >> "$W/repo/charts/$c/Chart.yaml"; done
    fi
    printf '# %s\n\n## History\n\n| Release | Date | Description |\n| ------- | ---- | ----------- |\n| 21.3.1 | 2026-01-01 | Create chart %s |\n' "$c" "$c" > "$W/repo/charts/$c/README.md"
    echo "key: value" > "$W/repo/charts/$c/values.yaml"
    cp "$W/repo/charts/$c/README.md" "$W/repo/docs/charts/$c.md"
    dg=$(fixture_digest "$c" 21.3.1)
    idx+="  $c:\n  - version: 21.3.1\n    digest: $dg\n    urls: [https://example.invalid/21/$c-21.3.1.tgz]\n"
  done
  printf "$idx" > "$W/repo/docs/repos/21/index.yaml"
  cp "$W/repo/docs/repos/21/index.yaml" "$W/served/21/index.yaml"
  G add -A && G commit -q -m "the charts of the batch" && G tag 21.3.1
  for r in origin gitlab; do rm -rf "$W/remote-$r.git"; "$REALGIT" init -q --bare "$W/remote-$r.git"; G remote remove "$r" 2>/dev/null; G remote add "$r" "$W/remote-$r.git"; done
  for c in $CHARTS; do echo "changed: yes" >> "$W/repo/charts/$c/values.yaml"; done
  G add -A && G commit -q -m "change every chart"
  reset_logs
}
publish_in_index() {   # publish_in_index CHART VERSION: the committed index of the main release, and the served one, now list the version (what make publish does)
  python3 -I - "$W/repo/docs/repos/21/index.yaml" "$1" "$2" "$(fixture_digest "$1" "$2")" <<'PY'
import sys, yaml
p, chart, version, digest = sys.argv[1:5]
d = yaml.safe_load(open(p))
d.setdefault('entries', {}).setdefault(chart, []).append({'version': version, 'digest': digest, 'urls': ['https://example.invalid/21/%s-%s.tgz' % (chart, version)]})
open(p, 'w').write(yaml.safe_dump(d))
PY
  cp "$W/repo/docs/repos/21/index.yaml" "$W/served/21/index.yaml"
  G add -A && G commit -q -m "publish $1 $2"
}
publish_all() {   # publish_all CHART...: each chart at the version of its Chart.yaml (one commit per chart, like a publish that lists them)
  local c; for c in "$@"; do publish_in_index "$c" "$(version_of "$c")"; done
}
wave() {   # wave GROUP [VERSION]: one run of the release command
  GROUP=$1 VERSION=${2:-21.3.2} DESC="the batch" run routerReleaseChartsOnly
}
plan() { RS plan --version "${1:-21.3.2}" --group "${2:-all}"; }

# 1. the group of a chart, from its name
setup
check "[[ \"\$(run chartGroup project) \$(run chartGroup operator) \$(run chartGroup sxapi) \$(run chartGroup unifai)\" == 'core core core core' ]]" "project, operator, sxapi and unifai are core"
check "[[ \"\$(run chartGroup cluster-nmstate) \$(run chartGroup example-catalog)\" == 'cluster example' ]]" "cluster-* and example-* names have their group"
check "[[ \"\$(run chartGroup chaos) \$(run chartGroup chaos-mesh) \$(run chartGroup chaosmonkey) \$(run chartGroup demo)\" == 'chaos chaos other other' ]]" "chaos and chaos-* are chaos, chaosmonkey and demo are other"

# 2. the computed set: one version above the highest in-batch dependency, V without one
plan > "$W/o2" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '^versions: 21.3.2 21.3.3 21.3.4\$' '$W/o2' && grep -q '^highest: 21.3.4\$' '$W/o2' && grep -q '^wave: 0 (version 21.3.2), 5 chart(s), 5 ready' '$W/o2'" "the computed set has three waves, 21.3.2 to 21.3.4, and wave 0 holds the five charts without in-batch dependency (rc=$rc)"
check "[[ \"\$(grep '^release: ' '$W/o2' | sed 's/^release: //' | sort | tr '\n' ',')\" == 'chaos-a 21.3.2,chaos-b 21.3.2,cluster-rbac 21.3.2,cluster-solo 21.3.2,project 21.3.2,' ]]" "wave 0 releases project, cluster-rbac, cluster-solo, chaos-a and chaos-b at V, beside core"
RS status --version 21.3.2 > "$W/o2s" 2>&1
check "grep -q '  wave 0, version 21.3.2, 5 chart(s):' '$W/o2s' && grep -q '  wave 1, version 21.3.3, 3 chart(s):' '$W/o2s' && grep -q '  wave 2, version 21.3.4, 2 chart(s):' '$W/o2s'" "make status prints the computed set (chart, version, wave) before anything runs"
plan 21.3.2 core > "$W/o2c" 2>&1
check "[[ \"\$(grep '^release: ' '$W/o2c' | tr '\n' ',')\" == 'release: project 21.3.2,' ]]" "GROUP=core narrows the wave to project"
# a cycle, an internal dependency that is not a chart, a chart outside the four groups: exit 2, nothing guessed
printf 'dependencies:\n  - name: unifai\n    version: 21.3.1\n    repository: %s/21\n' "$BASEURL" >> "$W/repo/charts/project/Chart.yaml"; G commit -q -am "a cycle"
plan > "$W/o2d" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'dependency cycle' '$W/o2d'" "a dependency cycle stops the plan with exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
printf 'dependencies:\n  - name: ghost\n    version: 21.3.1\n    repository: %s/21\n' "$BASEURL" >> "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "a ghost"
plan > "$W/o2e" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'ghost, which is not a chart' '$W/o2e'" "an internal dependency that is not a chart stops the plan with exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
mkdir -p "$W/repo/charts/demo"; printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\n' > "$W/repo/charts/demo/Chart.yaml"; G add -A; G commit -q -m "a chart outside the groups"
plan > "$W/o2f" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'demo belongs to none of the four groups' '$W/o2f'" "a chart outside the four groups stops the plan with exit 2 (rc=$rc)"
G reset -q --hard HEAD~1

# 3. the versions of the whole computed set are checked before anything is bumped or uploaded
reset_logs
GROUP=all DESC=t run routerReleaseChartsOnly > "$W/o3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'needs VERSION' '$W/o3' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a group without VERSION is refused (rc=$rc)"
GROUP=nope VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o3b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'GROUP takes all' '$W/o3b'" "an unknown group is refused (rc=$rc)"
INTERACTIVE=true GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o3c" 2>&1 < /dev/null; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'refused in interactive mode' '$W/o3c' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a group is refused in interactive mode: a typed version would replace the computed ones (rc=$rc)"
for v in 21.3.1 21.3.0; do
  wave all $v > "$W/o3d" 2>&1; rc=$?
  check "[[ $rc -ne 0 ]] && grep -q 'not above .tools/repo-release (21.3.1)' '$W/o3d' && [[ \$(calls '$W/aws.log') -eq 0 && \"\$(version_of project)\" == 21.3.1 ]]" "a base at $v, not above repo-release, is refused before anything is uploaded (rc=$rc)"
done
G tag 21.3.2
wave all > "$W/o3e" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'already a tag, and' '$W/o3e' && [[ \$(calls '$W/aws.log') -eq 0 && \"\$(version_of project)\" == 21.3.1 ]]" "the base 21.3.2 is a local tag: refused before anything is uploaded (rc=$rc)"
G tag -d 21.3.2 > /dev/null
for t in 21.3.3 21.3.4; do   # EVERY version of the set, not only the first (a tag that this clone has not fetched: on a remote)
  "$REALGIT" -C "$W/repo" push -q origin HEAD:refs/tags/$t
  wave all > "$W/o3e" 2>&1; rc=$?
  check "[[ $rc -ne 0 ]] && grep -q 'already a tag on origin' '$W/o3e' && [[ \$(calls '$W/aws.log') -eq 0 && \"\$(version_of project)\" == 21.3.1 ]]" "the version $t of the set is a tag on a remote: refused before anything is uploaded (rc=$rc)"
  "$REALGIT" -C "$W/remote-origin.git" tag -d "$t" > /dev/null
done
"$REALGIT" -C "$W/repo" push -q gitlab HEAD:refs/tags/21.3.4
wave all > "$W/o3f" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'already a tag on gitlab' '$W/o3f' && [[ \$(calls '$W/aws.log') -eq 0 && \"\$(version_of project)\" == 21.3.1 ]]" "the highest version of the set is a tag on a remote: refused (rc=$rc)"
"$REALGIT" -C "$W/remote-gitlab.git" tag -d 21.3.4 > /dev/null
G remote set-url origin "$W/does-not-exist.git"
wave all > "$W/o3g" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot read the tags of origin' '$W/o3g' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a remote that cannot be read stops the run before anything is uploaded (rc=$rc)"
G remote set-url origin "$W/remote-origin.git"
G checkout -q -B elsewhere
wave all > "$W/o3h" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a release runs on devel' '$W/o3h' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a group runs on the work branch only (rc=$rc)"
G checkout -q devel
: > "$W/repo/.tools/repo-release"; G commit -q -am "an empty repo-release"
wave all > "$W/o3i" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'does not hold a version X.Y.Z' '$W/o3i' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "an empty .tools/repo-release is refused (rc=$rc)"
check "! run releaseVersionFree 21.3.2 > '$W/o3j' 2>&1 && grep -q 'does not hold a version X.Y.Z: refused' '$W/o3j'" "releaseVersionFree itself refuses an empty .tools/repo-release"
G reset -q --hard HEAD~1

# 4. wave 0: released at V, nothing written but the charts; run again before the publish: nothing is released twice
wave all > "$W/o4" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(for c in project cluster-rbac cluster-solo chaos-a chaos-b; do version_of \$c; done | sort -u)\" == 21.3.2 ]] && [[ \"\$(version_of unifai)\" == 21.3.1 && \"\$(version_of cluster-redis)\" == 21.3.1 ]]" "wave 0 releases its five charts at 21.3.2 and nothing else (rc=$rc)"
check "[[ \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && ! G log --format=%s 21.3.1..HEAD | grep -q '^\[release\]'" "the wave did not write .tools/repo-release and made no [release] commit"
check "grep -q 'wave run done (5 chart(s))' '$W/o4' && grep -q 'make publish, then the same command again' '$W/o4'" "it says to publish and to run the same command again"
calls_before=$(calls "$W/aws.log")
wave all > "$W/o4b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'wait for the dependencies of the wave before them to be published' '$W/o4b' && [[ \$(calls '$W/aws.log') -eq $calls_before ]] && grep -q 'wait: unifai 21.3.3 for project' '$W/o4b'" "run again before the publish: nothing is released, it names what waits and for what (rc=$rc)"
check "[[ \"\$(RS open-batch | tr '\n' ',')\" == *'project 21.3.2'* ]]" "the batch is open: the charts released above repo-release are listed"

# 5. a plain release and a single-chart release refuse to run while a batch by waves is open
run routerChartRelease cluster-solo > "$W/o5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o5' && [[ \"\$(version_of cluster-solo)\" == 21.3.2 ]]" "make release CHART= refuses to run inside an open batch (rc=$rc)"
VERSION=21.3.9 run routerReleaseChartsOnly > "$W/o5b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o5b'" "a plain release-charts refuses to run inside an open batch (rc=$rc)"
GROUP=cluster run routerReleaseChartsOnly > "$W/o5c" 2>&1; rc=$?
check "[[ $rc -ne 0 ]]" "and GROUP without VERSION is still refused (rc=$rc)"

# 6. wave 1 only after the publish of wave 0, and its pins take the version of wave 0
publish_all project cluster-rbac cluster-solo chaos-a chaos-b
wave core > "$W/o6" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of unifai)\" == 21.3.3 && \"\$(version_of cluster-redis)\" == 21.3.1 && \"\$(version_of chaos)\" == 21.3.1 ]]" "GROUP=core releases only unifai of wave 1, at 21.3.3 (rc=$rc)"
check "[[ \"\$(pin_of unifai project)\" == 21.3.2 ]]" "unifai, released at 21.3.3, pins project 21.3.2 (core -> core)"
wave all > "$W/o6b" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-redis)\" == 21.3.3 && \"\$(version_of chaos)\" == 21.3.3 && \"\$(version_of cluster-3scale)\" == 21.3.1 ]] && grep -q 'unifai already released\|2 chart(s) of the wave' '$W/o6b'" "GROUP=all releases the rest of wave 1 and skips unifai, already released (rc=$rc)"
check "[[ \"\$(pin_of cluster-redis cluster-rbac)\" == 21.3.2 && \"\$(pin_of chaos chaos-a)\" == 21.3.2 && \"\$(pin_of chaos chaos-b)\" == 21.3.2 ]]" "cluster-redis pins cluster-rbac 21.3.2 and the chaos umbrella pins its two chaos-* at 21.3.2: the pins written by the release are those of wave 0"
wave all > "$W/o6c" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'nothing to release now' '$W/o6c' && grep -q 'wait: cluster-3scale 21.3.4 for cluster-redis' '$W/o6c'" "wave 1 released and not published: a new run releases nothing and says what waits for what (rc=$rc)"

# 7. wave 2, then the last publish: complete
publish_all unifai cluster-redis chaos
wave all > "$W/o7" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-3scale)\" == 21.3.4 && \"\$(version_of example-catalog)\" == 21.3.4 ]]" "wave 2 releases cluster-3scale and example-catalog at 21.3.4 (rc=$rc)"
check "[[ \"\$(pin_of cluster-3scale cluster-redis)\" == 21.3.3 && \"\$(pin_of example-catalog cluster-redis)\" == 21.3.3 ]]" "both pin cluster-redis 21.3.3: the chain of three and the link between groups take the version of the wave before"
VERSION=21.3.4 run routerReleaseClose > "$W/o7b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'released cluster-3scale' '$W/o7b'" "release-close refuses while the last wave is not published (rc=$rc)"
publish_all cluster-3scale example-catalog
wave all > "$W/o7c" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'the batch is complete: run make release-close VERSION=21.3.4' '$W/o7c'" "published: the command says that the batch is complete and gives the version to close (rc=$rc)"

# 8. release-close accepts exactly the computed set
VERSION=21.3.5 run routerReleaseClose > "$W/o8a" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'version-mismatch' '$W/o8a'" "a highest version that is not the computed one is refused, writing nothing (rc=$rc)"
VERSION=21.3.3 run routerReleaseClose > "$W/o8b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'not above\|above 21.3.3' '$W/o8b'" "a version below the highest chart is refused (rc=$rc)"
"$REALGIT" -C "$W/repo" push -q origin HEAD:refs/tags/21.3.3
VERSION=21.3.4 run routerReleaseClose > "$W/o8x" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'already a tag on origin' '$W/o8x'" "release-close checks every version of the set against the tags, not only the highest (21.3.3 is a tag on a remote) (rc=$rc)"
"$REALGIT" -C "$W/remote-origin.git" tag -d 21.3.3 > /dev/null
sed -i "/name: cluster-redis/{n;s/version: 21.3.3/version: 21.3.2/}" "$W/repo/charts/example-catalog/Chart.yaml"; G commit -q -am "[chart/example-catalog] 21.3.4 → 21.3.4 : a pin that is not the batch version"
VERSION=21.3.4 run routerReleaseClose > "$W/o8c" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'pin-not-in-batch example-catalog pins cluster-redis 21.3.2, the version released in this batch is 21.3.3' '$W/o8c'" "an in-batch pin that is not the version released in the batch is refused (rc=$rc)"
G reset -q --hard HEAD~1
# the reader of the batch fails on a clean tree: release-close stops, it does not go on with an empty answer
cp "$W/repo/docs/repos/21/index.yaml" "$W/index.keep"; printf 'entries: [this is not: an index\n' > "$W/repo/docs/repos/21/index.yaml"; G commit -q -am "a broken index"
VERSION=21.3.4 run routerReleaseClose > "$W/o8d" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'cannot read the committed index' '$W/o8d'" "release-close stops when the reader of the batch fails, writing nothing (rc=$rc)"
G reset -q --hard HEAD~1
# a staged-only change of the index file (the work tree file is the committed one again)
echo "# staged" >> "$W/repo/docs/repos/21/index.yaml"; G add docs/repos/21/index.yaml; G show HEAD:docs/repos/21/index.yaml > "$W/repo/docs/repos/21/index.yaml"
RS plan --version 21.3.2 > "$W/o8e" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'differs from HEAD' '$W/o8e'" "a change that is only staged in the index file is refused too (rc=$rc)"
G reset -q HEAD -- docs/repos/21/index.yaml; G checkout -q -- docs/repos/21/index.yaml
G checkout -q -B elsewhere
VERSION=21.3.4 run routerReleaseClose > "$W/o8f" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'a release runs on devel' '$W/o8f'" "release-close runs on the work branch only (rc=$rc)"
G checkout -q devel
guard_fails_after_write() { releaseGuard() { [[ "$*" == *".tools/repo-release"* ]] && return 1; return 0; }; routerReleaseClose; }
VERSION=21.3.4 run guard_fails_after_write > "$W/o8g" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && -z \"\$(G status --porcelain)\" ]]" "when the guard refuses after the write, .tools/repo-release is restored (rc=$rc)"
commit_fails() { gitCommitPaths() { return 1; }; routerReleaseClose; }
VERSION=21.3.4 run commit_fails > "$W/o8h" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && -z \"\$(G status --porcelain)\" && -z \"\$(G diff --cached --name-only)\" ]]" "when the commit fails, .tools/repo-release is restored and not staged (rc=$rc)"
commit_fails_staged() { gitCommitPaths() { git -C "$PROJECT_PATH" add -- .tools/repo-release .tools/release-batch; return 1; }; routerReleaseClose; }
VERSION=21.3.4 run commit_fails_staged > "$W/o8h2" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && -z \"\$(G status --porcelain)\" && -z \"\$(G diff --cached --name-only)\" ]] && G cat-file -e HEAD:.tools/release-batch && [[ -f '$W/repo/.tools/release-batch' ]]" "when the commit fails after the two files were staged, nothing stays staged, repo-release is restored and the batch file is back (rc=$rc)"
echo stray > "$W/repo/stray.txt"
VERSION=21.3.4 run routerReleaseClose > "$W/o8i" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]]" "release-close stops on an unexpected file in the tree (rc=$rc)"
rm -f "$W/repo/stray.txt"
VERSION=21.3.4 run routerReleaseClose > "$W/o8j" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.4 ]] && [[ \"\$(G log -1 --format=%s)\" == '[release] bump all charts to 21.3.4' ]] && [[ \"\$(G show --name-only --format= HEAD | sort | tr '\\n' ' ')\" == '.tools/release-batch .tools/repo-release ' ]] && ! G cat-file -e HEAD:.tools/release-batch 2>/dev/null && [[ ! -e '$W/repo/.tools/release-batch' ]]" "release-close writes the HIGHEST version of the batch, removes .tools/release-batch and commits those two files alone (rc=$rc)"
check "grep -q 'the signed tag is yours' '$W/o8j'" "and says that the signed tag is the owner's act"
check "grep -q 'make verify VERSION=21.3.2 CHARTS=\"' '$W/o8j' && grep -q 'make verify VERSION=21.3.4 CHARTS=\"' '$W/o8j'" "and prints one verification per version of the batch"
check "[[ -z \"\$(RS open-batch)\" ]]" "the batch is closed: nothing is open any more"
GROUP=all VERSION=21.3.5 DESC=t run routerReleaseChartsOnly > "$W/o8k" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'nothing to release' '$W/o8k' && [[ -z \"\$(G status --porcelain)\" ]]" "after the close the next batch has nothing to release until the charts change (rc=$rc)"

# 9. a base that is not the one of the open batch is refused and named, never skipped
setup
wave all 21.3.2 > /dev/null 2>&1
plan 21.3.5 > "$W/o9" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'a batch is open with the base 21.3.2' '$W/o9'" "a base that is not the one of the open batch is refused and named (rc=$rc)"
# the release commit counts only when it set Chart.yaml to its version
G commit -q --allow-empty -m "x"
sed -i 's/^version: 21.3.2/version: 21.3.7/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[chart/chaos-a] 21.3.2 → 21.3.2 : the subject says another version"
RS status > "$W/o9b" 2>&1
check "grep -q 'chaos-a\[p\]' <(RS status --version 21.3.2)" "a commit whose subject names another version than Chart.yaml is not a release commit"
G reset -q --hard HEAD~2
G commit -q --allow-empty -m "[chart/cluster-solo] 21.3.2 → 21.3.2 : a release subject on a commit that changed nothing"
check "grep -q 'cluster-solo\[r\]' <(RS status --version 21.3.2)" "a later empty commit does not touch the chart: its release commit stays the last one that touched it"
echo "# edit" >> "$W/repo/charts/cluster-solo/values.yaml"; G commit -q -am "[chart/cluster-solo] 21.3.2 → 21.3.2 : a release subject on a commit that did not change Chart.yaml"
check "grep -q 'cluster-solo\[p\]' <(RS status --version 21.3.2)" "a commit with a release subject that did not change Chart.yaml is not a release commit"
G reset -q --hard HEAD~2

# 10. the last tag: the highest exact tag of the line, WHETHER OR NOT devel contains it (the release tags sit on the merge commits of stable)
setup
G checkout -q -b stable-merge 21.3.1
G commit -q --allow-empty -m "a merge commit of stable"; G tag 21.3.9
G checkout -q devel
check "! G merge-base --is-ancestor 21.3.9 devel" "the fixture tag 21.3.9 is on a commit that devel does not contain (as 21.3.501 on the real repository)"
RS status > "$W/o10" 2>&1
check "grep -q '^last-tag: 21.3.9' '$W/o10'" "the last tag is 21.3.9 although devel does not contain it"
check "[[ \"\$(run chartListChangedAll | names)\" == '$(echo $CHARTS | tr ' ' '\n' | sort | tr '\n' ' ')' ]]" "every chart is changed since 21.3.9 on devel (the tree differs): the diff works against a tag that is not an ancestor"
# the stable merge that carries the very tree of devel (a release done, nothing changed since), which devel does not contain: nothing is changed since it, then one chart is
G tag -d 21.3.9 > /dev/null
G tag 21.3.9 "$(G commit-tree 'HEAD^{tree}' -p 21.3.1 -m 'a stable merge with the tree of devel')"
check "! G merge-base --is-ancestor 21.3.9 devel && [[ -z \"\$(run chartListChangedAll | names)\" ]]" "no chart is changed since a tag that carries the tree of devel, although devel does not contain the tag (the real shape of 21.3.501)"
echo "# a change" >> "$W/repo/charts/cluster-solo/values.yaml"; G commit -q -am "one change"
check "[[ \"\$(run chartListChangedAll | names)\" == 'cluster-solo ' ]]" "then only the chart changed on devel after it is selected"
G tag 21.3.10 stable-merge; G tag 22.0.1 stable-merge; G tag 21.3.99-rc1 stable-merge
RS status > "$W/o10b" 2>&1
check "grep -q '^last-tag: 21.3.10' '$W/o10b'" "the highest tag by number (21.3.10 over 21.3.9), not a 22.x tag, not a pre-release tag"
G tag -d 21.3.10 22.0.1 21.3.99-rc1 21.3.9 > /dev/null

# 11. status: the facts it reads, and what it refuses
setup
RS status > "$W/o11" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '^last-tag: 21.3.1' '$W/o11' && grep -q '^repo-release: 21.3.1' '$W/o11' && grep -q '^next-free-version: 21.3.2' '$W/o11' && grep -q '^open-batch: none' '$W/o11'" "status prints the last tag, repo-release, the next free version and the open batch (rc=$rc)"
check "grep -q '^group core: 2 charts, 2 changed since the last tag (pending 2, release commit made 0, published 0)' '$W/o11' && grep -q '^group chaos: 3 charts, 3 changed' '$W/o11' && grep -q '^index: the committed index' '$W/o11'" "status counts the changed charts of each group by state and says which index it reads"
RS status --group cluster > "$W/o11g" 2>&1
check "grep -q '^group cluster: 4 charts' '$W/o11g' && ! grep -q '^group core' '$W/o11g'" "status --group shows one group only"
GROUP=chaos run routerStatus > "$W/o11h" 2>&1
check "grep -q '^group chaos' '$W/o11h' && ! grep -q '^group cluster' '$W/o11h'" "GROUP filters make status"
check "[[ -z \"\$(G status --porcelain)\" ]]" "status writes nothing"
G tag 21.3.2; RS status > "$W/o11b" 2>&1
check "grep -q '^next-free-version: 21.3.3' '$W/o11b'" "the next free version skips a version that is a tag"
G tag -d 21.3.2 > /dev/null
echo "# edited" >> "$W/repo/docs/repos/21/index.yaml"
RS status > "$W/o11c" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'differs from HEAD' '$W/o11c' && ! grep -q Traceback '$W/o11c'" "status refuses an index that differs from HEAD (rc=$rc)"
G checkout -q -- docs/repos/21/index.yaml
printf 'apiVersion: v2\nname: cluster-solo\nversion: "21.3.1\\x1b[31mforged"\n' > "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "an escape"
RS status > "$W/o11d" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not X.Y.Z' '$W/o11d' && ! grep -q \$'\\x1b' '$W/o11d'" "a Chart.yaml version with an escape is refused, not printed (rc=$rc)"
G reset -q --hard HEAD~1
mkdir -p "$W/repo/charts/Bad;name"; printf 'version: 21.3.1\n' > "$W/repo/charts/Bad;name/Chart.yaml"; G add -A; G commit -q -m "a bad name"
RS status > "$W/o11e" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'not a chart name' '$W/o11e'" "a chart directory that is not a chart name is refused (rc=$rc)"
G reset -q --hard HEAD~1
printf '\xff\xfe not utf8\n' > "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "not utf-8"
RS status > "$W/o11f" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && ! grep -q Traceback '$W/o11f'" "a Chart.yaml that is not UTF-8 gives exit 2, not a traceback (rc=$rc)"
G reset -q --hard HEAD~1
python3 -I -c "print('a: ' + '[' * 3000 + ']' * 3000)" > "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "nested"
RS status > "$W/o11g2" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && ! grep -q Traceback '$W/o11g2'" "a deeply nested Chart.yaml gives exit 2, not a traceback (rc=$rc)"
G reset -q --hard HEAD~1
cp "$W/repo/.tools/config" "$W/config.keep"
printf 'HELM_REPO_AWSBUCKET="other"\n' >> "$W/repo/.tools/config"; G commit -q -am "a duplicate key"
RS plan --version 21.3.2 > "$W/o11i" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'HELM_REPO_AWSBUCKET is defined 2 times' '$W/o11i'" "a duplicate key of .tools/config is refused (rc=$rc)"
G reset -q --hard HEAD~1
sed -i 's/^HELM_REPO_AWSDC=.*/HELM_REPO_AWSDC=""/' "$W/repo/.tools/config"; G commit -q -am "an empty key"
RS plan --version 21.3.2 > "$W/o11j" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'HELM_REPO_AWSDC is empty' '$W/o11j'" "an empty key of .tools/config is refused (rc=$rc)"
G reset -q --hard HEAD~1
mv "$W/repo/.tools/repo-release" "$W/rr.bak"
RS status > "$W/o11k" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'repo-release differs from HEAD' '$W/o11k' && ! grep -q Traceback '$W/o11k'" "a missing repo-release (not the committed one) is a clean refusal, not a traceback (rc=$rc)"
mv "$W/rr.bak" "$W/repo/.tools/repo-release"
echo "not-a-version" > "$W/repo/.tools/repo-release"; G commit -q -am "a repo-release that is not a version"
RS status > "$W/o11l" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'does not hold a version' '$W/o11l'" "a committed repo-release that is not a version is a clean refusal (rc=$rc)"
G reset -q --hard HEAD~1
RS nothing > "$W/o11m" 2>&1; rc=$?
check "[[ $rc -eq 2 ]]" "an unknown subcommand is refused (rc=$rc)"
RS plan --version "21.3.3 " > "$W/o11n" 2>&1; rc=$?
check "[[ $rc -eq 2 ]]" "a version with a trailing blank is refused (rc=$rc)"
# a replaced index blob changes no verdict
idx_sha=$(G rev-parse HEAD:docs/repos/21/index.yaml); empty=$(printf 'entries: {}\n' | G hash-object -w --stdin)
G replace "$idx_sha" "$empty"
RS plan --version 21.3.2 > "$W/o11o" 2>&1; rc=$?
G replace -d "$idx_sha" > /dev/null
RS plan --version 21.3.2 > "$W/o11p" 2>&1
check "[[ $rc -eq 0 ]] && cmp -s '$W/o11o' '$W/o11p'" "a replace ref on the index blob does not change the plan (rc=$rc)"
check "! grep -nE \"subprocess\\.run\\(\\['git'\" '$ROOT/.tools/release-status.py' && grep -q \"'--no-replace-objects', '--no-optional-locks', '-c', 'core.fsmonitor=false'\" '$ROOT/.tools/release-status.py' && grep -q \"log.showSignature=false\" '$ROOT/.tools/release-status.py' && grep -q -- '--no-ext-diff' '$ROOT/.tools/release-status.py'" "release-status.py runs git without replace objects, optional locks, file system monitor, external diff, textconv or signature display"

# 11b. a single-chart release closes itself: it writes .tools/repo-release in its own release commit, after checking its version
setup
run routerChartRelease cluster-solo > "$W/o11s1" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-solo)\" == 21.3.2 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]] && G show --name-only --format= HEAD | grep -qx '.tools/repo-release' && G show --name-only --format= HEAD | grep -qx 'charts/cluster-solo/Chart.yaml' && [[ -z \"\$(G status --porcelain)\" ]]" "make release CHART= writes .tools/repo-release in the SAME release commit as the bump (rc=$rc)"
run routerChartRelease cluster-rbac > "$W/o11s2" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-rbac)\" == 21.3.3 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.3 ]]" "the next single-chart release is above repo-release, not above its own chart: 21.3.3 (rc=$rc)"
echo 21.3.19 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release at 21.3.19"
run routerChartRelease cluster-3scale > "$W/o11s3" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-3scale)\" == 21.3.20 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.20 ]]" "a chart far below repo-release gets the next version above repo-release (21.3.20), not its own next one (rc=$rc)"
echo 21.3.30 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release at 21.3.30"
reset_logs
VERSION=21.3.5 run routerChartRelease chaos-a > "$W/o11s4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'not above .tools/repo-release (21.3.30)' '$W/o11s4' && [[ \"\$(version_of chaos-a)\" == 21.3.1 && \$(calls '$W/aws.log') -eq 0 ]]" "a forced version that is not above repo-release is refused before anything is bumped or uploaded (rc=$rc)"
G tag 21.3.31
VERSION=21.3.31 run routerChartRelease chaos-a > "$W/o11s5" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'already a tag, and' '$W/o11s5' && [[ \"\$(version_of chaos-a)\" == 21.3.1 && \$(calls '$W/aws.log') -eq 0 ]]" "a version that is a local tag is refused before anything is bumped or uploaded (rc=$rc)"
G tag -d 21.3.31 > /dev/null
"$REALGIT" -C "$W/repo" push -q gitlab HEAD:refs/tags/21.3.31
VERSION=21.3.31 run routerChartRelease chaos-a > "$W/o11s6" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'already a tag on gitlab' '$W/o11s6' && [[ \"\$(version_of chaos-a)\" == 21.3.1 && \$(calls '$W/aws.log') -eq 0 ]]" "a version that only a remote holds as a tag is refused (rc=$rc)"
"$REALGIT" -C "$W/remote-gitlab.git" tag -d 21.3.31 > /dev/null
G remote set-url origin "$W/does-not-exist.git"
run routerChartRelease chaos-a > "$W/o11s7" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot read the tags of origin' '$W/o11s7' && [[ \"\$(version_of chaos-a)\" == 21.3.1 && \$(calls '$W/aws.log') -eq 0 ]]" "a remote that cannot be read stops a single-chart release before anything is bumped (rc=$rc)"
G remote set-url origin "$W/remote-origin.git"
# a failure after the release commit: no restore commit, repo-release stays at the version of the failed run (never tagged: make verify before the tag), and the printed retry at the next version passes
pkg_fails() { routerChartPackage() { return 1; }; routerChartRelease "$@"; }
run pkg_fails chaos-a > "$W/o11s8" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.31 && -z \"\$(G status --porcelain)\" ]] && G log -1 --format=%s | grep -q '^\[chart/chaos-a\] 21.3.1 → 21.3.31' && grep -q 'not fully published: do not tag it' '$W/o11s8'" "a package that fails after the release commit: repo-release stays at 21.3.31 in the release commit, no restore commit, the tree is clean, the run says not to tag it (rc=$rc)"
run routerChartRelease chaos-a > "$W/o11s8b" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of chaos-a)\" == 21.3.32 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.32 ]]" "the release again, at the next version, passes: the failed run is not an open batch (rc=$rc)"
G reset -q --hard HEAD~2
# the first retry published chaos-a 21.3.32 in the mirror and in the fake bucket: the same version is built again by the second case, with other bytes
rm -f "$W"/repo/.reposync/stable/chaos-a-21.3.32.tgz* "$W"/repo/.reposync/21/chaos-a-21.3.32.tgz* "$FAKE_S3_DIR"/sx-helm-repository-prod/stable/chaos-a-21.3.32.tgz* "$FAKE_S3_DIR"/sx-helm-repository-prod/21/chaos-a-21.3.32.tgz*
upload_fails() { awsS3FileUpload() { return 1; }; routerChartRelease "$@"; }
run upload_fails chaos-a > "$W/o11s9" 2>&1; rc=$?
sed -i 's/\x1b\[[0-9;]*m//g' "$W/o11s9"
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.31 && -z \"\$(G status --porcelain)\" ]] && grep -q 'upload of chaos-a-21.3.31.tgz to stable failed' '$W/o11s9' && grep -q 'make release CHART=chaos-a VERSION=21.3.32' '$W/o11s9'" "an upload that fails: the release fails, repo-release stays at the failed version and the printed command is the retry (rc=$rc)"
run routerChartRelease chaos-a > "$W/o11s9b" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of chaos-a)\" == 21.3.32 ]]" "the printed retry (the next version) passes on the full tool (rc=$rc)"
G reset -q --hard HEAD~2
commit_fails() { gitCommitPaths() { return 1; }; routerChartRelease "$@"; }
run commit_fails chaos-a > "$W/o11s10" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.30 && -z \"\$(G diff --cached --name-only)\" ]]" "a release commit that fails: repo-release is restored (nothing was committed) and nothing is staged (rc=$rc)"
G checkout -q -- .
# while a batch by waves is open, a single-chart release never jumps over it
setup
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
run routerChartRelease cluster-solo > "$W/o11s11" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o11s11' && [[ \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]]" "a single-chart release refuses to run inside an open wave batch and does not move repo-release (rc=$rc)"
check "grep -q 'single-chart release closes itself' '$ROOT/CLAUDE.md' && ! grep -q 'does \*\*not\*\* update' '$ROOT/CLAUDE.md'" "CLAUDE.md says that a single-chart release writes .tools/repo-release itself"

# 13. the state file of a batch: written by the first wave, checked against a fresh computation at every run, removed by the close
setup
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o13a" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of project)\" == 21.3.2 ]] && G cat-file -e HEAD:.tools/release-batch && G log --format=%s --name-only -1 -- .tools/release-batch | grep -q 'chart/project' && grep -q '^base 21.3.2\$' '$W/repo/.tools/release-batch' && grep -q '^highest 21.3.4\$' '$W/repo/.tools/release-batch' && grep -q '^unifai 21.3.3 1\$' '$W/repo/.tools/release-batch'" "the first wave writes .tools/release-batch in its first release commit: the base, the highest version and the computed set (rc=$rc)"
check "[[ \"\$(G log --format=%H -- .tools/release-batch | wc -l)\" -eq 1 ]]" "only the first release commit carries the file"
RS open-batch > "$W/o13b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -qx 'project 21.3.2' '$W/o13b'" "normal: a batch with one chart of the lowest wave released and the others not yet is open and consistent (rc=$rc)"
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o13c" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-solo)\" == 21.3.2 ]]" "normal: the same base finishes the lowest wave, a mix of released and not yet released rows (rc=$rc)"
VERSION=21.3.9 run routerReleaseChartsOnly > "$W/o13d" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o13d'" "a plain release-charts is refused while the file exists, whatever its VERSION (rc=$rc)"
VERSION=21.3.2 run routerReleaseChartsOnly > "$W/o13e" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o13e'" "even with the version of the open batch (no resume exception for the plain path) (rc=$rc)"
VERSION=21.3.2 INTERACTIVE=false run routerRelease release auto > "$W/o13f" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'a batch released by waves is open' '$W/o13f' && [[ -z \"\$(G tag --list '21.3.2')\" ]]" "release-oneshot is refused too, and tags nothing (rc=$rc)"
VERSION=21.3.2 run routerChartRelease cluster-redis > "$W/o13g" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of cluster-redis)\" == 21.3.1 ]]" "a single-chart release at the version of the batch does not wedge it: refused, nothing bumped (rc=$rc)"
# case 3: the file differs from a fresh computation (a version, a wave, the set)
sed -i 's/^unifai 21.3.3 1$/unifai 21.3.4 1/' "$W/repo/.tools/release-batch"; G commit -q -am "forged: a version"
RS open-batch > "$W/o13h" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'does not match the computation' '$W/o13h' && grep -q unifai '$W/o13h'" "case 3: a row with another version than the computation is exit 2 and names the chart (rc=$rc)"
VERSION=21.3.30 run routerChartRelease cluster-redis > "$W/o13h2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'does not match the computation' '$W/o13h2'" "and every release path refuses (here a single-chart release) (rc=$rc)"
G reset -q --hard HEAD~1
sed -i '/^cluster-solo /d' "$W/repo/.tools/release-batch"; G commit -q -am "forged: a row less"
RS open-batch > "$W/o13i" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'cluster-solo' '$W/o13i'" "case 1: a released chart that is not in the file is exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
sed -i 's/^base 21.3.2$/base 21.3.1/' "$W/repo/.tools/release-batch"; G commit -q -am "forged: a base"
RS open-batch > "$W/o13j" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not above' '$W/o13j'" "a base that is not above repo-release is exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
# the file lost: a release commit above repo-release and no file
G rm -q .tools/release-batch; G commit -q -m "the file is lost"
RS open-batch > "$W/o13k" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'and no .tools/release-batch' '$W/o13k'" "case 1: release commits above repo-release and no file is exit 2 (rc=$rc)"
for verb in "plan --version 21.3.2" "status" "close-blockers --highest 21.3.4"; do
  RS $verb > "$W/o13l" 2>&1; rc=$?
  check "[[ $rc -eq 2 ]]" "and so is '$verb' (rc=$rc)"
done
run routerChartRelease chaos-b > "$W/o13m" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'and no .tools/release-batch' '$W/o13m'" "and a single-chart release (rc=$rc)"
G reset -q --hard HEAD~1
# an unreadable file: edited in the work tree and not committed
printf 'garbage\n' > "$W/repo/.tools/release-batch"
RS open-batch > "$W/o13n" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'differs from HEAD' '$W/o13n'" "a batch file that is edited and not committed is exit 2 (rc=$rc)"
G checkout -q -- .tools/release-batch
# case 2: a release commit at another version than its row
sed -i 's/^version: 21.3.1$/version: 21.3.5/' "$W/repo/charts/cluster-redis/Chart.yaml"; G commit -q -am "[chart/cluster-redis] 21.3.1 → 21.3.5 : released at another version"
RS open-batch > "$W/o13o" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'released at 21.3.5, the batch file says 21.3.3' '$W/o13o'" "case 2: a release commit at another version than its row is exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
# the highest version of the file is the base plus its highest wave: a forged line is exit 2 even when every row is right
sed -i 's/^highest 21.3.4$/highest 21.3.9/' "$W/repo/.tools/release-batch"; G commit -q -am "forged: highest"
RS open-batch > "$W/o13o2" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'highest 21.3.9 is not the base' '$W/o13o2'" "a highest version that is not the base plus the highest wave is exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
# a chart that belongs to no group, changed since the tag, makes an open batch fail closed (a batch needs a group for every chart)
cp -r "$W/repo/charts/cluster-solo" "$W/repo/charts/zzz-solo"; sed -i 's/^name: cluster-solo$/name: zzz-solo/' "$W/repo/charts/zzz-solo/Chart.yaml"; G add -A; G commit -q -m "a chart outside the groups"
RS open-batch > "$W/o13o3" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'zzz-solo belongs to none of the four groups' '$W/o13o3'" "an open batch with a chart outside the four groups is exit 2 and names it (rc=$rc)"
G reset -q --hard HEAD~1
# case 4: a wave is never skipped
setup
GROUP=cluster VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
sed -i 's/^version: 21.3.1$/version: 21.3.3/' "$W/repo/charts/unifai/Chart.yaml"; G commit -q -am "[chart/unifai] 21.3.1 → 21.3.3 : a wave 1 chart released while project (wave 0) is not"
RS open-batch > "$W/o13p" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'a wave is never skipped' '$W/o13p'" "case 4: a chart of a higher wave released while a row of a lower wave has no release commit is exit 2 (rc=$rc)"
# case 5: a wave starts once the waves below it are published
setup
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
sed -i 's/^version: 21.3.1$/version: 21.3.3/' "$W/repo/charts/unifai/Chart.yaml"; G commit -q -am "[chart/unifai] 21.3.1 → 21.3.3 : a wave 1 chart released before wave 0 is published"
RS open-batch > "$W/o13q" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'released and not published while a chart of the wave 1 is released' '$W/o13q'" "case 5: a chart of a higher wave released while a lower wave is not published is exit 2 (rc=$rc)"
publish_all project cluster-rbac cluster-solo chaos-a chaos-b
RS open-batch > "$W/o13r" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "once the lower wave is published the same state is consistent (rc=$rc)"
# the leftover of the former single-chart release (a release commit above repo-release, no file) blocks every path until the owner commits repo-release
setup
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "[chart/cluster-solo] 21.3.1 → 21.3.2 : a release that did not write repo-release"
run routerChartRelease chaos-a > "$W/o13s" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'and no .tools/release-batch' '$W/o13s'" "the leftover of a release that did not write repo-release blocks every release path until the owner commits repo-release (rc=$rc)"
echo 21.3.2 > "$W/repo/.tools/repo-release"; G commit -q -am "the owner closes the leftover"
RS open-batch > "$W/o13t" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "and after it the state is consistent (rc=$rc)"

# the scope of a batch: RELEASE_ALL=true takes every chart, also those that did not change since the last tag, and the open-batch check of the next run computes the same set
setup
G tag -d 21.3.1 > /dev/null; G tag 21.3.1
echo "changed: again" >> "$W/repo/charts/project/values.yaml"; G commit -q -am "change project only"
RELEASE_ALL=true GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o13u" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-solo)\" == 21.3.2 ]] && grep -q '^scope all\$' '$W/repo/.tools/release-batch'" "RELEASE_ALL=true: the unchanged charts are in the batch and the file says scope all (rc=$rc)"
RS open-batch > "$W/o13v" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -qx 'cluster-solo 21.3.2' '$W/o13v'" "and the next run, which computes the set from the file, finds the same set (rc=$rc)"
# the scope of the open batch is the scope of its file: the close and its versions refuse the other one (a close without RELEASE_ALL would accept a smaller set)
RS close-blockers --highest 21.3.4 > "$W/o13w" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'the open batch has the scope \"all\"' '$W/o13w'" "release-close without RELEASE_ALL on an open batch of scope all is refused (rc=$rc)"
RS versions --highest 21.3.4 > "$W/o13w2" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'the open batch has the scope \"all\"' '$W/o13w2'" "and so are the versions of its close (rc=$rc)"
RS close-blockers --highest 21.3.4 --all > "$W/o13w3" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'pending' '$W/o13w3'" "with RELEASE_ALL the close names what is still pending (rc=$rc)"
# an orphan release is seen through a later commit on the chart: a docs commit does not hide it
setup
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
echo "more" >> "$W/repo/charts/project/README.md"; G commit -q -am "[docs] project readme"
G rm -q .tools/release-batch; G commit -q -m "the file is lost"
RS open-batch > "$W/o13x" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'and no .tools/release-batch' '$W/o13x'" "a release commit above repo-release with no file is exit 2 also when a docs commit touched the chart later (rc=$rc)"
run routerChartRelease unifai > "$W/o13x2" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of unifai)\" == 21.3.1 ]]" "and a single-chart release is refused, nothing bumped (rc=$rc)"
# a batch that cannot go on (a released chart changed after its release): the plan names the way out, and the way out works
setup
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
echo "more" >> "$W/repo/charts/project/README.md"; G commit -q -am "[docs] project readme after its release"
RS plan --version 21.3.2 > "$W/o13y" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] || grep -q 'version-not-below project' '$W/o13y'" "the plan of the stuck batch names the chart"
check "grep -q 'the owner abandons the batch: ONE commit on devel' '$W/o13y' && grep -q 'to the highest version that is RELEASED' '$W/o13y' && ! grep -q 'released AND published' '$W/o13y'" "and the way out: one commit that removes the file and sets repo-release to the highest RELEASED version"
echo 21.3.2 > "$W/repo/.tools/repo-release"; G rm -q .tools/release-batch; G add .tools/repo-release; G commit -q -m "abandon the batch"   # the highest RELEASED version: project is not published yet
RS open-batch > "$W/o13z" 2>&1; rc=$?
check "[[ $rc -eq 0 && -z \"\$(cat '$W/o13z')\" ]]" "K1: after the abandon commit, made before any publish, nothing is open and nothing is exit 2 (rc=$rc)"
RS status > "$W/o13z0" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '^released-not-published: project 21.3.2' '$W/o13z0'" "K1: the chart that is released and not published is listed (rc=$rc)"
RS plan --version 21.3.3 > "$W/o13z1" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'released and not published: project 21.3.2. Publish them first' '$W/o13z1'" "K1: the next batch waits for its publication, and says so (rc=$rc)"
GROUP=all VERSION=21.3.3 DESC=t run routerReleaseChartsOnly > "$W/o13z1b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of project)\" == 21.3.2 ]]" "K1: and nothing is released meanwhile (rc=$rc)"
publish_all project
GROUP=all VERSION=21.3.3 DESC=t run routerReleaseChartsOnly > "$W/o13z2" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of project)\" == 21.3.3 ]] && G cat-file -e HEAD:.tools/release-batch" "and once it is published the next batch starts above it, with its own file (rc=$rc)"

# 14. the findings of the security review of v8
# G2: a group goes on only in the lowest incomplete wave of the WHOLE batch
setup
GROUP=cluster VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o14a" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-rbac)\" == 21.3.2 && \"\$(version_of project)\" == 21.3.1 ]]" "G2: GROUP=cluster releases its charts of wave 0 (rc=$rc)"
publish_all cluster-rbac cluster-solo
GROUP=cluster VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o14b" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of cluster-redis)\" == 21.3.1 ]] && grep -q 'the lowest wave (0, version 21.3.2) holds charts of other groups' '$W/o14b'" "G2: the same group again does not go above a wave that core and chaos have not released (rc=$rc)"
RS open-batch > "$W/o14c" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "G2: and the batch is not wedged (rc=$rc)"
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o14d" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of project)\" == 21.3.2 ]]" "G2: the other groups release their wave 0 after it (rc=$rc)"
# G3: a failed single-chart release is not closed: it is listed, and it blocks the tag and the close
setup
pkg_fails2() { routerChartPackage() { return 1; }; routerChartRelease "$@"; }
VERSION=21.3.2 run pkg_fails2 chaos-a > "$W/o14e" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]]" "G3: a single-chart release whose package fails has written repo-release (rc=$rc)"
RS unpublished > "$W/o14f" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -qx 'chaos-a 21.3.2' '$W/o14f'" "G3: it is listed as released and not served (rc=$rc)"
RS status > "$W/o14g" 2>&1
check "grep -q '^released-not-published: chaos-a 21.3.2' '$W/o14g'" "G3: make status shows it"
RS plan --version 21.3.3 > "$W/o14h" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'released and not published: chaos-a 21.3.2' '$W/o14h'" "H2: no batch is opened while it exists: the plan asks to publish first (rc=$rc)"
# H1: a later commit on the chart does not hide it
echo "more" >> "$W/repo/charts/chaos-a/README.md"; G commit -q -am "[docs] chaos-a readme"
RS unpublished > "$W/o14h2" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o14h2'" "H1: a docs commit on the chart does not hide it from the list of released-not-published charts"
run releaseTagPreflight > "$W/o14h3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'released and not served' '$W/o14h3'" "H1: and the tag preflight still refuses (rc=$rc)"
run releaseTagPreflight > "$W/o14i" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'released and not served' '$W/o14i'" "G3: the tag preflight refuses while it exists (rc=$rc)"
publish_all chaos-a
RS unpublished > "$W/o14j" 2>&1
check "[[ -z \"\$(cat '$W/o14j')\" ]]" "G3: once the index serves it nothing is listed"
# G4 and G5: the plain path checks its version, and writes repo-release only when something was released
setup
echo 21.3.7 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release 21.3.7"; G tag 21.3.7
VERSION=21.3.3 run routerReleaseChartsOnly > "$W/o14k" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.7 && \"\$(G log -1 --format=%s)\" == 'repo-release 21.3.7' ]] && grep -q 'is not above .tools/repo-release' '$W/o14k'" "G4: a plain release-charts at a version below repo-release is refused, writes nothing (rc=$rc)"
VERSION=21.3.8 run routerReleaseChartsOnly > "$W/o14l" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.7 && \"\$(G log -1 --format=%s)\" == 'repo-release 21.3.7' ]] && grep -q 'nothing was released' '$W/o14l'" "G4: a plain release-charts that releases nothing does not commit repo-release (rc=$rc)"
VERSION=21.3.3 INTERACTIVE=false RELEASE_UNSIGNED_TAG=yes run routerRelease release auto > "$W/o14l2" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.7 && -z \"\$(G tag --list '21.3.3')\" && \$(calls '$W/aws.log') -eq 0 ]] && grep -q 'is not above .tools/repo-release' '$W/o14l2'" "G4: release-oneshot at a version below repo-release is refused before anything is bumped, tagged or uploaded (rc=$rc)"
G update-index --skip-worktree .tools/repo-release; echo 21.3.0 > "$W/repo/.tools/repo-release"
VERSION=21.3.9 run routerReleaseChartsOnly > "$W/o14m" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'differs from HEAD' '$W/o14m'" "G5: a repo-release hidden from git by skip-worktree is refused, the committed value is the reference (rc=$rc)"
G update-index --no-skip-worktree .tools/repo-release; G checkout -q -- .tools/repo-release
RS plan --version 21.3.2 > "$W/o14n" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not above .tools/repo-release' '$W/o14n'" "G5: a plan at a base that is not above the committed repo-release is exit 2 even with no batch file (rc=$rc)"
# G6: a package in the mirror for a chart with no release commit is an error
setup
mkdir -p "$W/repo/.reposync/21"; : > "$W/repo/.reposync/21/project-21.3.2.tgz"
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o14o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of project)\" == 21.3.1 ]] && grep -q 'has no release commit at 21.3.2' '$W/o14o'" "G6: a stray package in the mirror is a named error and a non-zero exit, not a skip (rc=$rc)"
# G7: a chart that is packaged again has its pins checked
setup
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
publish_all project cluster-rbac cluster-solo chaos-a chaos-b
# the global pin check of bump-pins is stubbed away (the fixture charts all pin the version they have): only the check of the batch can refuse the repackage
no_global_pin_check() { python3() { if [[ "$*" == *"bump-pins.py --check-offline"* ]]; then return 0; fi; command python3 "$@"; }; }
wave1_pkg_fails() { no_global_pin_check; routerChartPackage() { return 1; }; routerReleaseChartsOnly; }
retry_no_global() { no_global_pin_check; routerReleaseChartsOnly; }
GROUP=all VERSION=21.3.2 DESC=t run wave1_pkg_fails > "$W/o14p" 2>&1
sed -i '/name: cluster-rbac/{n;s/version: .*/version: 21.3.1/}' "$W/repo/charts/cluster-redis/Chart.yaml"; G commit -q -am "[chart/cluster-redis] 21.3.3 → 21.3.3 : a pin that is not the batch"
reset_logs
GROUP=all VERSION=21.3.2 DESC=t run retry_no_global > "$W/o14q" 2>&1; rc=$?
sed -i 's/\x1b\[[0-9;]*m//g' "$W/o14q"
check "[[ $rc -ne 0 ]] && grep -q 'cluster-redis is not packaged again: a pin is not the version computed' '$W/o14q' && ! grep -q 'cluster-redis-21.3' '$W/aws.log'" "G7: a chart that is packaged again with a wrong pin is refused before anything is signed or uploaded (rc=$rc)"
# G8: a chart of an open batch whose upload failed gets no single-chart retry to print
setup
upload_fails_wave() { awsS3FileUpload() { return 1; }; routerReleaseChartsOnly; }
GROUP=core VERSION=21.3.2 DESC=t run upload_fails_wave > "$W/o14r" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'part of an open batch' '$W/o14r' && ! grep -q 'make release CHART=project' '$W/o14r'" "G8: the retry of a chart of an open batch is the group command, not a single-chart release that the batch refuses (rc=$rc)"

# .tools/config is the committed one: an edit in the work tree is refused by the reader
setup
sed -i 's/^RETIRED_CHARTS=.*/RETIRED_CHARTS="project"/' "$W/repo/.tools/config"
RS status > "$W/o14w" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q '.tools/config differs from HEAD' '$W/o14w'" "a .tools/config that differs from HEAD is exit 2 (rc=$rc)"
G checkout -q -- .tools/config
# H2: the publish after wave 0 indexes a single-chart release: it must not be in the batch (the plan asks to publish before the batch is opened)
setup
pkg_fails3() { routerChartPackage() { return 1; }; routerChartRelease "$@"; }
VERSION=21.3.2 run pkg_fails3 unifai > /dev/null 2>&1
RS plan --version 21.3.3 > "$W/o15a" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'released and not published: unifai 21.3.2' '$W/o15a'" "H2: a failed single-chart release stops the opening of a batch (rc=$rc)"
GROUP=all VERSION=21.3.3 DESC=t run routerReleaseChartsOnly > "$W/o15b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of project)\" == 21.3.1 ]]" "H2: and the wave run releases nothing (rc=$rc)"
publish_all unifai
RS plan --version 21.3.3 > "$W/o15c" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "H2: once the index serves it the batch can be opened (rc=$rc)"
# H3: a line with no committed index yet has nothing published: not an error
setup
G rm -q docs/repos/21/index.yaml 2>/dev/null; rm -f "$W/repo/docs/repos/21/index.yaml"; G commit -q -m "no index" 2>/dev/null
RS unpublished > "$W/o15d" 2>&1; rc=$?
check "[[ $rc -eq 0 && -z \"\$(cat '$W/o15d')\" ]]" "H3: a line with no index at HEAD lists nothing and is not an error (rc=$rc)"
run releaseTagPreflight > "$W/o15e" 2>&1; rc=$?
check "! grep -q 'cannot read' '$W/o15e'" "H3: and the tag preflight does not stop on the missing index"
# S1: a failed repack releases nothing else in the run, and the lowest wave counts the unpublished chart
setup
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
publish_all project cluster-rbac chaos-a chaos-b
# cluster-solo (wave 0) released and not published, its package gone from the mirror
rm -f "$W"/repo/.reposync/stable/cluster-solo-21.3.2.tgz* "$W"/repo/.reposync/21/cluster-solo-21.3.2.tgz*
RS plan --version 21.3.2 > "$W/o15f" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '^state: publish' '$W/o15f' && grep -q '^unpublished: cluster-solo' '$W/o15f' && ! grep -q '^release:' '$W/o15f'" "S1: the lowest wave counts the unpublished chart: nothing of the next wave is planned (rc=$rc)"
repack_fails() { routerChartRepackage() { return 1; }; routerReleaseChartsOnly; }
GROUP=all VERSION=21.3.2 DESC=t run repack_fails > "$W/o15g" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of cluster-redis)\" == 21.3.1 ]] && grep -q 'Nothing else is released in this run' '$W/o15g'" "S1: a run in which a repack failed releases nothing else (rc=$rc)"
# S2: the plain path refuses a stray package like the wave path
setup
mkdir -p "$W/repo/.reposync/21"; : > "$W/repo/.reposync/21/cluster-solo-21.3.2.tgz"
VERSION=21.3.2 run routerReleaseChartsOnly > "$W/o15h" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'cluster-solo: .* is in the mirror but the chart has no release commit' '$W/o15h'" "S2: a stray package on the plain path is a named error and repo-release is not written (rc=$rc)"
# S3: a oneshot that releases nothing spends no version, no tag, no push
setup
G tag 21.3.9
VERSION=21.3.10 INTERACTIVE=false RELEASE_UNSIGNED_TAG=yes run routerRelease release auto > "$W/o15i" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && -z \"\$(G tag --list '21.3.10')\" ]] && grep -q 'nothing was released: no repo-release, no merge, no tag, no push' '$W/o15i'" "S3: release-oneshot with nothing to release writes no repo-release and makes no tag (rc=$rc)"
# S4: a run of several charts prints no single-chart retry
plain_upload_fails() { awsS3FileUpload() { return 1; }; routerReleaseChartsOnly; }
setup
VERSION=21.3.2 run plain_upload_fails > "$W/o15j" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && ! grep -q 'make release CHART=' '$W/o15j' && grep -q 'part of a run of several charts' '$W/o15j'" "S4: no single-chart retry is printed by a plain run (rc=$rc)"
# M01 and M03: a batch file that is not the committed one, and a header that is not the exact line
setup
printf 'junk\n' > "$W/repo/.tools/release-batch"
RS open-batch > "$W/o14s" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'exists in the work tree or the index but not at HEAD' '$W/o14s'" "a batch file that is in the work tree and not at HEAD is exit 2 (rc=$rc)"
rm -f "$W/repo/.tools/release-batch"
printf 'junk\n' > "$W/repo/.tools/release-batch"; G add -f .tools/release-batch
RS open-batch > "$W/o14t" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'exists in the work tree or the index but not at HEAD' '$W/o14t'" "and so is one that is only staged (rc=$rc)"
G reset -q HEAD -- .tools/release-batch; rm -f "$W/repo/.tools/release-batch"
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
sed -i '1s/.*/# another header/' "$W/repo/.tools/release-batch"; G commit -q -am "forged: the header"
RS open-batch > "$W/o14u" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not in the expected format' '$W/o14u'" "a first line that is not the exact header is exit 2 (rc=$rc)"
G reset -q --hard HEAD~1
# wrong-highest of the close: no state of the files reaches it (the file is checked first and a highest version moves every computed version), so the check is tested on its own
cat > "$W/wh.py" <<PY
import importlib.util, sys, io, contextlib
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
real = rs.batch_state
rs.batch_state = lambda root, tag, rr: (lambda b: (b[0], '21.3.9') + tuple(b[2:]))(real(root, tag, rr))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rs.cmd_close_blockers(sys.argv[1], '21.3.4', False)
print(buf.getvalue())
PY
python3 -I "$W/wh.py" "$W/repo" > "$W/o14v" 2>&1
check "grep -q '^wrong-highest the open batch has the highest version 21.3.9, not 21.3.4' '$W/o14v'" "close-blockers names a highest version that is not the one of the open batch"

# 16. the findings of the security review of v10 (K1 to K5)
# K3: a new major line is not blocked by the charts of the line before it
setup
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "[chart/cluster-solo] 21.3.1 → 21.3.2 : released"
echo 21.3.2 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
publish_all cluster-solo
sed -i 's/^STABLE_MAINRELEASE="21"/STABLE_MAINRELEASE="22"/' "$W/repo/.tools/config"; G commit -q -am "open the line 22"
RS unpublished > "$W/o16a" 2>&1; rc=$?
check "[[ $rc -eq 0 && -z \"\$(cat '$W/o16a')\" ]]" "K3: with the line 22 committed, a chart released and published on the line 21 is not listed (rc=$rc)"
RS plan --version 22.0.1 > "$W/o16b" 2>&1
check "! grep -q 'Publish them first' '$W/o16b'" "K3: and the plan of the line 22 is not refused for it"
# K4: a rule on the version, whatever the commits of the chart are
pkg_fails4() { routerChartPackage() { return 1; }; routerChartRelease "$@"; }
failed_single() { setup; VERSION=21.3.2 run pkg_fails4 chaos-a > /dev/null 2>&1; }
unindex() {   # unindex CHART: the committed index, and the served one, do not list the chart at all (the first release of a chart)
  python3 -I - "$W/repo/docs/repos/21/index.yaml" "$1" <<'PY'
import sys, yaml
p, chart = sys.argv[1:3]
d = yaml.safe_load(open(p)); d['entries'].pop(chart, None); open(p, 'w').write(yaml.safe_dump(d))
PY
  cp "$W/repo/docs/repos/21/index.yaml" "$W/served/21/index.yaml"
  G add -A; G commit -q -m "the index lists no $1"
}
revert_reapply() {   # revert_reapply CHART: the release is reverted and reapplied by hand, with other subjects
  sed -i 's/^version: 21.3.2$/version: 21.3.1/' "$W/repo/charts/$1/Chart.yaml"; G commit -q -am "Revert the release of $1"
  sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$W/repo/charts/$1/Chart.yaml"; G commit -q -am "Reapply it"
}
failed_single
sed -i 's/^version: 21.3.2$/version: "21.3.2"  # tidy/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] tidy chaos-a"
RS unpublished > "$W/o16c" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16c'" "K4: a quoted version with a comment, set by another commit, does not hide it"
failed_single
revert_reapply chaos-a
RS unpublished > "$W/o16d" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16d'" "K4: a revert and a reapply, with other subjects, do not hide it"
run releaseTagPreflight > "$W/o16d2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'released and not served' '$W/o16d2'" "K4: and the tag preflight still refuses (rc=$rc)"
# S1: whatever the Chart.yaml says now, the highest release that no index serves is listed: a hand edit to a version that is neither served nor released does not hide it
for v in 21.3.1 21.2.9 21.4.0; do
  failed_single; unindex chaos-a
  sed -i "s/^version: 21.3.2$/version: $v/" "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] tidy chaos-a"
  RS unpublished > "$W/o16d4" 2>&1
  check "grep -qx 'chaos-a 21.3.2' '$W/o16d4'" "S1: a hand edit of the version to $v after the failed release does not hide it"
done
# a chart that the index does not list at all (the first release of a chart): only the release commit says it, and an attribute that hides Chart.yaml must not hide it
failed_single
unindex chaos-a
revert_reapply chaos-a
RS unpublished > "$W/o16d3" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16d3'" "K4: a revert and a reapply do not hide a chart that the index does not list (nothing but the release commit says that it was released)"
failed_single
unindex chaos-a
printf 'charts/*/Chart.yaml binary\n' > "$W/repo/.gitattributes"; G add -A; G commit -q -m "mark Chart.yaml as binary"
RS unpublished > "$W/o16e" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16e'" "K4: a chart that is not in the index and an attribute that marks Chart.yaml as binary do not hide it"
# N1: a chart that no index lists: only the release commit says that it was released, wherever it sits in the history
failed_single; unindex chaos-a
sed -i 's/^version: 21.3.2$/version: "21.3.2"  # tidy/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] tidy chaos-a"
RS unpublished > "$W/o16i" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16i'" "N1: a quoted version with a comment does not hide a chart that the index does not list"
run releaseTagPreflight > "$W/o16i2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'released and not served' '$W/o16i2'" "N1: and the tag preflight refuses (rc=$rc)"
failed_single; unindex chaos-a
sed -i 's/^version: 21.3.2$/version : 21.3.2/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] tidy chaos-a again"
RS unpublished > "$W/o16j" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16j'" "N1: a space before the colon does not hide it either"
# the same on a new line with no index at all
failed_single
sed -i 's/^STABLE_MAINRELEASE="21"/STABLE_MAINRELEASE="22"/' "$W/repo/.tools/config"; G commit -q -am "open the line 22"
mkdir -p "$W/repo/.reposync/22"
VERSION=22.0.1 run pkg_fails4 cluster-solo > "$W/o16k0" 2>&1
sed -i 's/^version: 22.0.1$/version: "22.0.1"  # tidy/' "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "[docs] tidy cluster-solo"
RS unpublished > "$W/o16k" 2>&1
check "grep -qx 'cluster-solo 22.0.1' '$W/o16k'" "N1: and on a new line with no index: the failed first release of a chart is listed after a tidy commit"
# N4: an unpublished chart of the line before stays listed when a new line is committed
failed_single
sed -i 's/^STABLE_MAINRELEASE="21"/STABLE_MAINRELEASE="22"/' "$W/repo/.tools/config"; G commit -q -am "open the line 22"
# the index of the line 22 serves that version of chaos-a, the index of its own line does not: the chart is listed
mkdir -p "$W/repo/docs/repos/22"; printf 'apiVersion: v1\nentries:\n  chaos-a:\n  - version: 21.3.2\n    digest: d\n    urls: [https://example.invalid/22/chaos-a-21.3.2.tgz]\n' > "$W/repo/docs/repos/22/index.yaml"; G add -A; G commit -q -m "an index of the line 22"
RS unpublished > "$W/o16l" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16l'" "N4: with the line 22 committed, a chart of the line 21 that its own index does not serve stays listed"
# P2: no leading zero in any number of a version: the release stays listed, and every other verb refuses the Chart.yaml (exit 2)
for v in 021.3.2 21.03.2 21.3.02; do
  failed_single
  sed -i "s/^version: 21.3.2$/version: $v/" "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] chaos-a"
  RS unpublished > "$W/o16m" 2>&1
  check "grep -qx 'chaos-a 21.3.2' '$W/o16m'" "P2: the version $v does not hide the failed release"
  RS status > "$W/o16m2" 2>&1; rc=$?
  check "[[ $rc -eq 2 ]]" "P2: and the version $v is not a version: status is exit 2 (rc=$rc)"
done
# N2: a git that fails is an error, never an empty answer
failed_single
cat > "$W/n2.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
rs.GIT = ['false']
try:
    print('answer:', repr(getattr(rs, sys.argv[3])(sys.argv[2], 'chaos-a', *sys.argv[4:])))
except SystemExit as e:
    print('exit', e.code)
PY
python3 -I "$W/n2.py" "$W/repo" "$W/repo" release_version > "$W/o16n" 2>&1
check "grep -qx 'exit 2' '$W/o16n'" "N2: release_version stops (exit 2) when git fails, it does not answer that nothing was released"
python3 -I "$W/n2.py" "$W/repo" "$W/repo" highest_release > "$W/o16n2" 2>&1
check "grep -qx 'exit 2' '$W/o16n2'" "N2: highest_release stops (exit 2) when git fails"
# a git that fails only for one command: the walk of the history works, the confirmation of the commit does not
cat > "$W/gitw.sh" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do [[ "$a" == "$FAIL_SUB" ]] && exit 1; done
exec "$REALGIT_FOR_WRAPPER" "$@"
SH
chmod +x "$W/gitw.sh"
cat > "$W/n2b.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
rs.GIT = [sys.argv[2]] + rs.GIT[1:]
try:
    print('answer:', repr(rs.highest_release(sys.argv[1], 'chaos-a')))
except SystemExit as e:
    print('exit', e.code)
PY
for sub_ in diff-tree cat-file ls-tree; do
  FAIL_SUB=$sub_ REALGIT_FOR_WRAPPER="$REALGIT" python3 -I "$W/n2b.py" "$W/repo" "$W/gitw.sh" > "$W/o16n3" 2>&1
  check "grep -qx 'exit 2' '$W/o16n3'" "N2: a git that fails only for $sub_ is exit 2, not an empty answer"
done
FAIL_SUB=nothing REALGIT_FOR_WRAPPER="$REALGIT" python3 -I "$W/n2b.py" "$W/repo" "$W/gitw.sh" > "$W/o16n4" 2>&1
check "grep -qx \"answer: '21.3.2'\" '$W/o16n4'" "N2: and the same wrapper that fails nothing gives the release (the stub itself works)"
# N3 and S2: a mirror directory that is missing or cannot be used stops a release before the bump, the version is not spent
for state in line-missing mirror-missing line-is-a-file line-mode-000 line-mode-555 line-mode-300 stable-mode-555 stable-missing line-symlink line-dangling mirror-symlink; do
  setup
  D="$W/repo/.reposync"
  case $state in
    line-missing) rm -rf "$D/21" ;;
    mirror-missing) rm -rf "$D" ;;
    line-is-a-file) rm -rf "$D/21"; : > "$D/21" ;;
    line-mode-000) chmod 000 "$D/21" ;;
    line-mode-555) chmod 555 "$D/21" ;;
    line-mode-300) chmod 300 "$D/21" ;;
    stable-mode-555) chmod 555 "$D/stable" ;;
    stable-missing) rm -rf "$D/stable" ;;
    line-symlink) rm -rf "$D/21"; mkdir -p "$W/outside-mirror"; ln -s "$W/outside-mirror" "$D/21" ;;
    line-dangling) rm -rf "$D/21"; ln -s "$W/no-such-directory" "$D/21" ;;
    mirror-symlink) mv "$D" "$W/real-mirror"; ln -s "$W/real-mirror" "$D" ;;
  esac
  VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o16o" 2>&1; rc=$?
  chmod -R u+rwx "$D" 2>/dev/null
  check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'is missing, is a symbolic link, or cannot be searched, read and written: nothing bumped' '$W/o16o' && [[ -z \"\$(ls -A '$W/outside-mirror' 2>/dev/null)\" ]]" "S2: $state: the release stops before the bump, the version is not spent, nothing is written through a link (rc=$rc)"
done
# P1: a merge hides nothing: a side branch cut before the release commit writes the quoted version, the merge resolves to it
failed_single; unindex chaos-a
REL=$(G log --format=%H -1 --grep='^\[chart/chaos-a\]')
BR=$(G rev-parse --abbrev-ref HEAD)
G checkout -q -b side "$REL^"
sed -i 's/^version: 21.3.1$/version: "21.3.2"  # tidy/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[docs] tidy chaos-a"
G checkout -q "$BR"
G merge -q --no-ff -X theirs side -m "merge the side branch" > /dev/null 2>&1
check "grep -q 'tidy' '$W/repo/charts/chaos-a/Chart.yaml' && [[ \"\$(G log --format=%s -- charts/chaos-a/Chart.yaml | grep -c 'chart/chaos-a')\" -eq 0 ]]" "P1: the merge resolved to the side, and the default history of Chart.yaml does not show the release commit (the premise)"
RS unpublished > "$W/o16q" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o16q'" "P1: the release commit that the default history hides is found with the full history of the merge"
# S1: the HIGHEST release decides: released again at a higher version that fails too, the higher one is listed; once the index serves it nothing is listed
failed_single
VERSION=21.3.3 run pkg_fails4 chaos-a > "$W/o16u0" 2>&1
RS unpublished > "$W/o16u1" 2>&1
check "grep -qx 'chaos-a 21.3.3' '$W/o16u1' && ! grep -q '21.3.2' '$W/o16u1'" "S1: the second failed release (21.3.3) is the one that is listed, not the first"
publish_in_index chaos-a 21.3.3
RS unpublished > "$W/o16u2" 2>&1
check "[[ -z \"\$(cat '$W/o16u2')\" ]]" "S1: once the index serves the highest release the older failed one is not listed: releasing again ends it"
# S1: a release above repo-release is a release of the open batch (or an orphan, which the batch check refuses): it is not a failed single release and is not listed
setup
GROUP=all VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > /dev/null 2>&1
RS open-batch > "$W/o16w" 2>&1
RS unpublished > "$W/o16v" 2>&1
check "[[ -n \"\$(cat '$W/o16w')\" && -z \"\$(cat '$W/o16v')\" ]]" "S1: the charts of the first wave of an open batch (above repo-release, not published) are the batch's, not a failed single release"
# M2: a release subject whose Chart.yaml does not hold that version is not a release
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
sed -i 's/^version: 21.3.1$/version: 21.3.3/' "$W/repo/charts/chaos-a/Chart.yaml"; G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.9 : a subject that Chart.yaml does not confirm"
RS unpublished > "$W/o16r" 2>&1
check "! grep -q 'chaos-a' '$W/o16r'" "M2: a release subject whose Chart.yaml holds another version is not a release"
# A1: a release commit ABOVE repo-release does not hide the failed release below it, whatever follows it (a docs commit back, a revert, a typo that was reverted)
CHA="$W/repo/charts/chaos-a/Chart.yaml"
for v in 21.3.9 21.9.9; do
  failed_single
  sed -i "s/^version: 21.3.2$/version: $v/" "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.2 → $v : a release above repo-release"
  sed -i "s/^version: $v$/version: 21.3.2/" "$CHA"; G commit -q -am "[docs] chaos-a back to 21.3.2"
  RS unpublished > "$W/o17a" 2>&1
  check "grep -qx 'chaos-a 21.3.2' '$W/o17a'" "A1: a release commit at $v (above repo-release), then a docs commit back, does not hide the failed release at 21.3.2"
  RS status > "$W/o17a2" 2>&1
  check "grep -q '^released-not-published: chaos-a 21.3.2' '$W/o17a2'" "A1: and make status says so ($v)"
done
failed_single
sed -i 's/^version: 21.3.2$/version: 21.3.9/' "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.2 → 21.3.9 : a release above repo-release"
G revert --no-edit HEAD > /dev/null 2>&1
RS unpublished > "$W/o17b" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o17b'" "A1: a release above repo-release that is reverted does not hide the failed release below it"
failed_single
sed -i 's/^version: 21.3.2$/version: 211.3.2/' "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.2 → 211.3.2 : a typo"
G revert --no-edit HEAD > /dev/null 2>&1
VERSION=21.3.3 run pkg_fails4 chaos-a > "$W/o17c0" 2>&1
RS unpublished > "$W/o17c" 2>&1
check "grep -qx 'chaos-a 21.3.3' '$W/o17c' && ! grep -q '211' '$W/o17c'" "A1: a typo release at 211.3.2 that was reverted does not hide the next failed release (21.3.3 is listed)"
publish_in_index chaos-a 21.3.3
RS unpublished > "$W/o17c2" 2>&1
check "[[ -z \"\$(cat '$W/o17c2')\" ]]" "A1: and once 21.3.3 is published nothing is listed: there is no lockout"
# M2: a LATER release-shaped commit at a LOWER version does not replace the highest release
failed_single
sed -i 's/^version: 21.3.2$/version: 21.3.1/' "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.2 → 21.3.1 : a later commit at a lower version"
RS unpublished > "$W/o17d" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o17d' && ! grep -q '21.3.1' '$W/o17d'" "M2: a later release-shaped commit at a lower version (served) does not hide the highest release (21.3.2)"
# PB2: the version of a failed release is not used again, even when its release commit is reverted (the exact version only)
failed_single
REL=$(G log --format=%H -1 --grep='^\[chart/chaos-a\]')
G revert --no-edit "$REL" > /dev/null 2>&1
check "[[ \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && \"\$(version_of chaos-a)\" == 21.3.1 ]]" "PB2: the revert of the release commit puts repo-release and the version back (the premise)"
RS status > "$W/o17e" 2>&1
check "grep -q '^next-free-version: 21.3.3 ' '$W/o17e'" "PB2: the next free version skips the version of the reverted release (21.3.3, not 21.3.2)"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o17f" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'a release commit of the chart already set this version' '$W/o17f'" "PB2: a single release at the version of the reverted release is refused, nothing is bumped (rc=$rc)"
RS plan --version 21.3.2 > "$W/o17g" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'version-already-released chaos-a' '$W/o17g'" "PB2: the plan of a batch whose computed version for the chart is that version is refused (rc=$rc)"
VERSION=21.3.3 run routerChartRelease chaos-a > "$W/o17h" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(version_of chaos-a)\" == 21.3.3 ]]" "PB2: and the exact version only: the release at 21.3.3 goes through (rc=$rc)"
# PB2: a subject that Chart.yaml does not confirm uses no version; a confirmed release does, and the verb refuses a version with a leading zero
setup
sed -i 's/^version: 21.3.1$/version: 21.3.3/' "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.2 : a subject that Chart.yaml does not confirm"
RS version-used --chart chaos-a --version 21.3.2 > "$W/o17n" 2>&1; rc=$?
check "[[ $rc -eq 0 && -z \"\$(cat '$W/o17n')\" ]]" "PB2: a release subject whose Chart.yaml holds another version uses no version (rc=$rc)"
failed_single
RS version-used --chart chaos-a --version 21.3.2 > "$W/o17o" 2>&1
RS version-used --chart chaos-a --version 21.3.3 > "$W/o17o2" 2>&1
check "grep -qx used '$W/o17o' && [[ -z \"\$(cat '$W/o17o2')\" ]]" "PB2: the version of a confirmed release is used, the next one is not (the exact version only)"
setup
RS plan --version 021.3.2 > "$W/o17o3" 2>&1; rc=$?
check "[[ $rc -eq 2 ]]" "L1: release-status.py refuses a version with a leading zero in --version (rc=$rc)"
# F1: GIT_* of the caller is not read; a graft file hides nothing
failed_single
GIT_LITERAL_PATHSPECS=1 RS unpublished > "$W/o17i" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o17i'" "F1: GIT_LITERAL_PATHSPECS=1 does not empty the walk of the Chart.yaml files"
GIT_GLOB_PATHSPECS=1 GIT_NOGLOB_PATHSPECS=1 RS unpublished > "$W/o17i2" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o17i2'" "F1: nor do GIT_GLOB_PATHSPECS and GIT_NOGLOB_PATHSPECS"
echo "# a later commit" >> "$W/repo/charts/chaos-a/values.yaml"; G commit -q -am "[docs] a commit after the release"
G rev-parse HEAD > "$W/repo/.git/info/grafts"
check "[[ \"\$(G log --oneline | wc -l)\" -eq 1 && -z \"\$(G log --format=%s | grep '^.chart/chaos-a.')\" ]]" "F3: a graft file makes the head a root commit and the release commit is out of the history (the premise)"
RS unpublished > "$W/o17j" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o17j'" "F3: a graft file hides no release commit"
rm -f "$W/repo/.git/info/grafts"
# F2: a release subject whose Chart.yaml does not parse is an error, not a commit to skip
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
printf 'version: [\n' > "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : a Chart.yaml that does not parse"
RS unpublished > "$W/o17k" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'does not parse' '$W/o17k'" "F2: a release commit that changed Chart.yaml to a file that does not parse stops the verb (exit 2), it is not skipped (rc=$rc)"
# MF1: no config of git changes what the walk reads. The log re-encodes a subject to i18n.logOutputEncoding, which defaults to i18n.commitEncoding: UTF-16 made the walk empty with exit 0
for key in i18n.logOutputEncoding i18n.commitEncoding; do
  for where in local global; do
    failed_single
    if [[ $where == local ]]; then G config "$key" UTF-16; else "$REALGIT" config --global "$key" UTF-16; fi
    check "[[ -z \"\$(G log --format=%s | grep chart/chaos-a)\" ]]" "MF1: the premise, with $key=UTF-16 ($where) git log no longer shows the subject of the release commit"
    RS unpublished > "$W/o18a" 2>&1; rc=$?
    RS version-used --chart chaos-a --version 21.3.2 > "$W/o18b" 2>&1
    RS status > "$W/o18c" 2>&1
    check "[[ $rc -eq 0 ]] && grep -qx 'chaos-a 21.3.2' '$W/o18a' && grep -qx used '$W/o18b' && grep -q '^released-not-published: chaos-a 21.3.2' '$W/o18c'" "MF1: $key=UTF-16 ($where) does not hide the failed release: unpublished, version-used and status (rc=$rc)"
    "$REALGIT" config --global --unset "$key" 2> /dev/null; G config --unset "$key" 2> /dev/null
  done
done
# MF1b: a release commit MADE while i18n.commitEncoding was set carries an `encoding` header, and the log reads its ASCII subject as that encoding: the subject is read from the object
setup
G config i18n.commitEncoding UTF-16
VERSION=21.3.2 run pkg_fails4 chaos-a > /dev/null 2>&1
G config --unset i18n.commitEncoding
check "[[ -n \"\$(G cat-file commit HEAD | grep -a '^encoding UTF-16')\" ]] && ! G log --format=%s -1 | grep -q 'chart/chaos-a'" "MF1b: the premise, the release commit has an encoding header and git log does not show its subject"
RS unpublished > "$W/o18d" 2>&1
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18e" 2>&1
check "grep -qx 'chaos-a 21.3.2' '$W/o18d' && grep -qx used '$W/o18e'" "MF1b: a release commit made under i18n.commitEncoding=UTF-16 is still a release commit (its subject is read from the commit object)"
# MF1c: an `encoding` header that no codec knows does not make a release commit unreadable (the header is not used to decode: a message cannot hold the NUL bytes of UTF-16)
setup
G config i18n.commitEncoding NOSUCH-CODEC
VERSION=21.3.2 run pkg_fails4 chaos-a > /dev/null 2>&1
G config --unset i18n.commitEncoding
check "[[ -n \"\$(G cat-file commit HEAD | grep -a '^encoding NOSUCH-CODEC')\" ]]" "MF1c: the premise, the release commit has an encoding header that no codec knows"
RS unpublished > "$W/o18d2" 2>&1; rc=$?
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18e2" 2>&1
check "[[ $rc -eq 0 ]] && grep -qx 'chaos-a 21.3.2' '$W/o18d2' && grep -qx used '$W/o18e2'" "MF1c: a release commit with an unknown encoding header is still a release commit (rc=$rc)"
# MF1d: a commit with a very large message in the history of a Chart.yaml is not a release, and it locks nothing: it is read in a bound and the rest is thrown away, the stream stays in step
# (the failed release below it, and the failed release above it, are still read)
failed_single
python3 -I - "$W/big-message.txt" <<'PY'
import sys
open(sys.argv[1], 'w').write('[docs] a commit with a very large message\n\n' + 'x' * 300000 + '\n')
PY
echo "# a comment" >> "$CHA"; G commit -q -a -F "$W/big-message.txt"
echo "# another comment" >> "$CHA"; G commit -q -a -m "[docs] a small commit after the large one"
RS unpublished > "$W/o18l" 2>&1; rc=$?
RS status > "$W/o18l2" 2>&1; rc2=$?
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18l3" 2>&1
check "[[ $rc -eq 0 && $rc2 -eq 0 ]] && grep -qx 'chaos-a 21.3.2' '$W/o18l' && grep -q '^released-not-published: chaos-a 21.3.2' '$W/o18l2' && grep -qx used '$W/o18l3'" "MF1d: a commit of 300 KB in the history of a Chart.yaml is not a release and does not lock the verbs, the failed release before and after it is read (rc=$rc, $rc2)"
# make status prints the WHOLE list of the released and not published charts (the pair gate of /publish reads every row): 14 charts, none cut
setup
for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14; do
  mkdir -p "$W/repo/charts/cluster-y$i"; printf 'apiVersion: v2\nname: cluster-y%s\ndescription: test\ntype: application\nversion: 21.3.2\nappVersion: "1"\n' "$i" > "$W/repo/charts/cluster-y$i/Chart.yaml"
  G add -A; G commit -q -m "[chart/cluster-y$i] 21.3.1 → 21.3.2 : a release that is not published"
done
echo 21.3.2 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
RS status > "$W/o18s" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(grep -c 'cluster-y' <(grep '^released-not-published:' '$W/o18s' | tr ',' '\n'))\" -eq 14 ]] && grep -q 'cluster-y14 21.3.2' '$W/o18s' && ! grep -q '\.\.\.' <(grep '^released-not-published:' '$W/o18s')" "status prints the 14 charts that are released and not published, none cut (rc=$rc)"
# MF2: a subject that is long is CUT, never dropped: a release whose description was long (the legacy entry point does not cap it) is still a release, confirmed by its Chart.yaml like any other
for len_ in 5000 70000; do
  setup
  echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
  python3 -I - "$W/big-message.txt" "$len_" <<'PY'
import sys
open(sys.argv[1], 'w').write('[chart/chaos-a] 21.3.1 → 21.3.5 : ' + 'x' * int(sys.argv[2]) + '\n')
PY
  sed -i 's/^version: 21.3.1$/version: 21.3.5/' "$CHA"; G commit -q -a -F "$W/big-message.txt"
  RS unpublished > "$W/o18m" 2>&1; rc=$?
  RS version-used --chart chaos-a --version 21.3.5 > "$W/o18m2" 2>&1
  check "[[ $rc -eq 0 ]] && grep -qx 'chaos-a 21.3.5' '$W/o18m' && grep -qx used '$W/o18m2'" "MF2: a release subject of $len_ characters is read as a release (cut, not dropped), listed and used (rc=$rc)"
done
# MF2: the same with a Chart.yaml that does not hold the version: a forged long subject is like a forged short one, it is not a release
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
python3 -I - "$W/big-message.txt" <<'PY'
import sys
open(sys.argv[1], 'w').write('[chart/chaos-a] 21.3.1 → 21.3.5 : ' + 'x' * 5000 + '\n')
PY
echo "# an edit that does not set the version" >> "$CHA"; G commit -q -a -F "$W/big-message.txt"
RS unpublished > "$W/o18n" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! grep -q chaos-a '$W/o18n'" "MF2: a forged long subject that its Chart.yaml does not confirm is not a release (rc=$rc)"
# MF2: a description of 5000 characters through routerChartRelease itself (the legacy entry point has no router): refused before anything changes; 300 goes through and is used
setup
DESC=$(printf 'a%.0s' $(seq 1 5000)) VERSION=21.3.2 run pkg_fails4 chaos-a > "$W/o18o" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && \"\$(G log --format=%s -1)\" == 'change every chart' ]] && grep -q 'the description is 5000 characters long, the limit is 300: nothing bumped' '$W/o18o'" "MF2: a description of 5000 characters is refused by routerChartRelease before anything is bumped (rc=$rc)"
DESC=$(printf 'a%.0s' $(seq 1 301)) VERSION=21.3.2 run pkg_fails4 chaos-a > "$W/o18p" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 ]] && grep -q 'the description is 301 characters long' '$W/o18p'" "MF2: and 301 characters too (rc=$rc)"
DESC=$(printf 'a%.0s' $(seq 1 300)) VERSION=21.3.2 run pkg_fails4 chaos-a > "$W/o18q" 2>&1
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18q2" 2>&1
check "grep -qx used '$W/o18q2' && ! grep -q 'characters long' '$W/o18q'" "MF2: 300 characters is accepted, the release commit exists and its version is used"
# the legacy positional description (no DESC in the environment) is checked too
setup
run pkg_fails4 chaos-a auto 21.3.2 "$(printf 'a%.0s' $(seq 1 400))" > "$W/o18r" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 ]] && grep -q 'the description is 400 characters long' '$W/o18r'" "MF2: the positional description of the legacy entry point is checked too (rc=$rc)"
# MF3: the release commit is READ BACK: a commit-msg hook (local, or through a global core.hooksPath) that prefixes the subject would hide a failed release from every gate
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nsed -i "1s/^/TICKET-1 /" "$1"\n' > "$W/repo/.git/hooks/commit-msg"; chmod +x "$W/repo/.git/hooks/commit-msg"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o19a" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 && -z \"\$(G diff --cached --name-only)\" ]] && grep -q 'the release commit is not the one that was written' '$W/o19a' && ! grep -q 'put-object' '$W/aws.log'" "MF3: a commit-msg hook that prefixes the subject stops the release, the commit is undone, nothing is staged, nothing is uploaded (rc=$rc)"
setup
mkdir -p "$W/hooks"; printf '#!/bin/sh\nsed -i "1s/^/TICKET-2 /" "$1"\n' > "$W/hooks/commit-msg"; chmod +x "$W/hooks/commit-msg"
"$REALGIT" config --global core.hooksPath "$W/hooks"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o19b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' ]] && grep -q 'the release commit is not the one that was written' '$W/o19b' && ! grep -q 'put-object' '$W/aws.log'" "MF3: the same through a global core.hooksPath (rc=$rc)"
"$REALGIT" config --global --unset core.hooksPath
setup
# and a hook that leaves the subject alone does not stop it (the release goes as far as the package, which fails here)
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nexit 0\n' > "$W/repo/.git/hooks/commit-msg"; chmod +x "$W/repo/.git/hooks/commit-msg"
VERSION=21.3.2 run pkg_fails4 chaos-a > "$W/o19c" 2>&1
RS version-used --chart chaos-a --version 21.3.2 > "$W/o19c2" 2>&1
check "grep -qx used '$W/o19c2' && ! grep -q 'is not the one that was written' '$W/o19c'" "MF3: a commit-msg hook that leaves the subject alone does not stop the release (the release commit exists)"
rm -f "$W/repo/.git/hooks/commit-msg"
# the recovery is named: after the read-back refuses, the bump is still in the working tree, and the message gives the command that clears it
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nsed -i "1s/^/TICKET-3 /" "$1"\n' > "$W/repo/.git/hooks/commit-msg"; chmod +x "$W/repo/.git/hooks/commit-msg"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20a" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'git checkout HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md' '$W/o20a'" "FU1: the message names the recovery of a refused read-back (rc=$rc)"
G checkout -q HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md
check "[[ -z \"\$(G status --porcelain)\" ]]" "FU1: and that command leaves the tree clean"
# F1: a commit that fails (a pre-commit hook that exits 1) leaves nothing staged, and the printed command, run as it is printed, leaves the tree clean and the next release possible
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nexit 1\n' > "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/.git/hooks/pre-commit"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20g" 2>&1; rc=$?
check "[[ $rc -ne 0 && -z \"\$(G diff --cached --name-only)\" && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'git commit failed' '$W/o20g' && grep -q 'git checkout HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md' '$W/o20g'" "FU1: a commit that fails leaves nothing staged and names the recovery (rc=$rc)"
G checkout -q HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md
rm -f "$W/repo/.git/hooks/pre-commit"
VERSION=21.3.2 run pkg_fails4 chaos-a > "$W/o20h" 2>&1
RS version-used --chart chaos-a --version 21.3.2 > "$W/o20h2" 2>&1
check "! grep -q 'does not own' '$W/o20h' && grep -qx used '$W/o20h2'" "FU1: after the printed command the next release is not stopped by the files of the failed one (it goes as far as the commit)"
rm -f "$W/repo/.git/hooks/pre-commit"
# F2: the files of the new commit cannot be listed and the undo fails: the status 3, nothing says that nothing was committed
setup
FAKE_GIT_DIFFTREE_FAIL=1 FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20i" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]] && grep -q 'could not be undone: STOP' '$W/o20i' && ! grep -q 'bump not committed' '$W/o20i' && ! grep -q 'nothing is committed' '$W/o20i'" "FU1: when the files of the commit cannot be listed and the undo fails the release stops with status 3 (rc=$rc)"
rm -f "$W/repo/.git/hooks/commit-msg"
# (3) a pre-commit hook that rewrites the version of Chart.yaml in the index leaves the subject alone: the read-back also checks the version that the commit holds
setup
mkdir -p "$W/repo/.git/hooks"
cat > "$W/repo/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
blob=$(git show :charts/chaos-a/Chart.yaml | sed 's/^version: 21.3.2$/version: 21.3.9/' | git hash-object -w --stdin) || exit 1
git update-index --cacheinfo 100644,$blob,charts/chaos-a/Chart.yaml
HOOK
chmod +x "$W/repo/.git/hooks/pre-commit"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'does not hold what the working tree has' '$W/o20b' && ! grep -q 'put-object' '$W/aws.log'" "FU1: a pre-commit hook that rewrites the version in the index stops the release, the commit is undone, nothing is uploaded (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"
# (4) the undo itself fails: the commit exists, the release stops with its own status, nothing says that nothing was committed, repo-release is not put back
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nsed -i "1s/^/TICKET-4 /" "$1"\n' > "$W/repo/.git/hooks/commit-msg"; chmod +x "$W/repo/.git/hooks/commit-msg"
FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20c" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 && \"\$(G log --format=%s -1)\" == TICKET-4* ]] && grep -q 'could not be undone: STOP' '$W/o20c' && ! grep -q 'bump not committed' '$W/o20c' && ! grep -q 'git checkout' '$W/o20c'" "FU1: when the undo fails the release stops with its own status: no 'not committed', repo-release is not put back (rc=$rc)"
rm -f "$W/repo/.git/hooks/commit-msg"
# (4b) the same status when the undo of a commit that held a file that was not asked for fails
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\necho x > extra-file.txt\ngit add extra-file.txt\n' > "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/.git/hooks/pre-commit"
FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o20f" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]] && grep -q 'that were not asked for' '$W/o20f' && grep -q 'could not be undone: STOP' '$W/o20f' && ! grep -q 'bump not committed' '$W/o20f'" "FU1: when the undo of a commit with an extra file fails the release stops with its own status too (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"
# (1) a gitlink where Chart.yaml should be: cat-file -s says the size of the commit object, git show prints its diff: the type is checked first, on one object name
setup
BR=$(G rev-parse --abbrev-ref HEAD)
G checkout -q -b bigside
python3 -I -c "open('$W/repo/big.txt', 'w').write('x\n' * 200000)"
G add big.txt && G commit -q -m "a big side commit"
BIG=$(G rev-parse HEAD)
G checkout -q "$BR"
G update-index --add --cacheinfo "160000,$BIG,charts/chaos-a/Chart.yaml"
G commit -q -m "a gitlink in place of Chart.yaml"
check "[[ \"\$(G cat-file -s HEAD:charts/chaos-a/Chart.yaml)\" -lt 1000 && \"\$(G show HEAD:charts/chaos-a/Chart.yaml | wc -c)\" -gt 262144 ]]" "FU1: the premise, the size of the object of a gitlink is small and git show of it is large"
RS status > "$W/o20d" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not a file (it is a commit)' '$W/o20d' && ! grep -q Traceback '$W/o20d'" "FU1: a gitlink in place of Chart.yaml at HEAD is exit 2, its type is named, it is not read (rc=$rc)"
# (2) a locale that is not UTF-8: the arrow of the subject, in the argument, is the same bytes
if LC_ALL=en_US.iso885915 python3 -I -c 'import sys; sys.exit(0 if "8859" in sys.getfilesystemencoding().replace("-", "") else 1)' 2>/dev/null; then
  setup
  VERSION=21.3.2 run pkg_fails4 chaos-a > /dev/null 2>&1
  MSG=$(G log -1 --format=%B)
  LC_ALL=en_US.iso885915 python3 -I "$W/repo/.tools/release-status.py" "$W/repo" head-subject-is chaos-a 21.3.2 "$MSG" > "$W/o20e" 2>&1; rc=$?
  check "[[ $rc -eq 0 ]]" "FU1: under a locale that is not UTF-8 the subject with its arrow is read back right (rc=$rc)"
else
  echo "skip FU1: the locale en_US.iso885915 is not installed"
fi
# SF5: a commit-graph whose changed-path filters are zeroed empties the walk of one chart (rc 0): the tool runs with no commit-graph
failed_single
G commit-graph write --reachable --changed-paths > /dev/null 2>&1
python3 -I - "$W/repo/.git/objects/info/commit-graph" <<'PY'
import struct, sys, os
p = sys.argv[1]
os.chmod(p, 0o644)
d = bytearray(open(p, 'rb').read())
chunks = [(bytes(d[8 + 12 * i:12 + 12 * i]), struct.unpack('>Q', d[12 + 12 * i:20 + 12 * i])[0]) for i in range(d[6] + 1)]
ids = [c for c, _ in chunks]
a, b = chunks[ids.index(b'BDAT')][1], chunks[ids.index(b'BDAT') + 1][1]
for i in range(a + 12, b):
    d[i] = 0
open(p, 'wb').write(d)
PY
check "[[ \"\$(G log --format=%H -- charts/chaos-a/Chart.yaml | wc -l)\" -eq 0 ]]" "SF5: the premise, with the zeroed filters git log of one chart is empty"
RS version-used --chart chaos-a --version 21.3.2 > "$W/o19d" 2>&1; rc=$?
RS unpublished > "$W/o19d2" 2>&1
check "[[ $rc -eq 0 ]] && grep -qx used '$W/o19d' && grep -qx 'chaos-a 21.3.2' '$W/o19d2'" "SF5: a zeroed commit-graph does not empty the walk: used and listed (rc=$rc)"
# SF6 and the other settings of git that change the output: column.ui=always (one line for git tag --list), log.follow, a commit-graph read
failed_single
G tag 21.3.0
"$REALGIT" config --global column.ui always; "$REALGIT" config --global log.follow true; "$REALGIT" config --global core.commitGraph true
check "[[ \"\$(G tag --list | wc -l)\" -eq 1 ]]" "SF6: the premise, column.ui=always puts the tags on one line"
RS status > "$W/o19e" 2>&1; rc=$?
run releaseLastTag > "$W/o19e2" 2>&1
check "[[ $rc -eq 0 ]] && grep -q '^last-tag: 21.3.1\$' '$W/o19e' && grep -q '^released-not-published: chaos-a 21.3.2' '$W/o19e' && [[ \"\$(cat '$W/o19e2')\" == 21.3.1 ]]" "SF6: with column.ui=always, log.follow=true and core.commitGraph=true the last tag is read right, by the tool and by the cli (rc=$rc)"
# W07: the `git tag --list` of .tools/release-preflight.sh is pinned with -c column.ui=never too (the line of the file is run here, column.ui=always is still set)
pf_line=$(grep -m1 "tag --list" "$ROOT/.tools/release-preflight.sh")
pf_last=$(cd "$W/repo" && last= && eval "$pf_line" >/dev/null 2>&1; printf %s "$last")
pf_want=$(G -c column.ui=never tag --list '[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)
check "[[ -n '$pf_want' && '$pf_last' == '$pf_want' ]] && [[ \"\$(G tag --list | wc -l)\" -eq 1 ]]" "W07: with column.ui=always the preflight reads the last tag right ('$pf_last' wanted '$pf_want')"
"$REALGIT" config --global --unset column.ui; "$REALGIT" config --global --unset log.follow; "$REALGIT" config --global --unset core.commitGraph
# SF7: the Chart.yaml at HEAD is read with the same guards: an alias bomb as a version, a Chart.yaml above 256 KB
setup
python3 -I - "$CHA" <<'PY'
import sys
lines = ['l0: &l0 [x, x, x, x]']
for i in range(1, 40):
    lines.append('l%d: &l%d [*l%d, *l%d, *l%d, *l%d]' % (i, i, i - 1, i - 1, i - 1, i - 1))
open(sys.argv[1], 'w').write('apiVersion: v2\nname: chaos-a\n' + '\n'.join(lines) + '\nversion: *l39\n')
PY
G commit -q -am "an alias bomb as the version of a chart"
timeout 60 python3 -I "$W/repo/.tools/release-status.py" "$W/repo" status > "$W/o19f" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not a string or a number' '$W/o19f' && ! grep -q Traceback '$W/o19f'" "SF7: an alias bomb as the version of a chart at HEAD is exit 2, it is not expanded (rc=$rc)"
setup
python3 -I - "$CHA" <<'PY'
import sys
open(sys.argv[1], 'w').write('apiVersion: v2\nname: chaos-a\nversion: 21.3.1\n' + '# pad\n' * 60000)
PY
G commit -q -am "a Chart.yaml of 360 KB"
timeout 60 python3 -I "$W/repo/.tools/release-status.py" "$W/repo" status > "$W/o19g" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is larger than 262144 bytes' '$W/o19g'" "SF7: a Chart.yaml of more than 256 KB at HEAD is exit 2, it is not read (rc=$rc)"
# m09b (lens C of the security review): a release subject whose Chart.yaml parses to a list is not a release, exit 0, no traceback
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
printf -- '- version: 21.3.3\n' > "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : a Chart.yaml that is a list"
G checkout -q HEAD~1 -- charts/chaos-a/Chart.yaml; G commit -q -am "[docs] fixed"
RS unpublished > "$W/o19h" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! grep -q Traceback '$W/o19h'" "m09b: a Chart.yaml that is a list at a release commit is not a release, and no traceback (rc=$rc)"
# L-l and L-k: an empty walk of a path that exists at HEAD is exit 2; a blank line is a line of white space only
setup
LLK=$(python3 -I - "$W/repo" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
root = sys.argv[1]
ok = rs.subject_of('a\n \nb') == 'a' and rs.subject_of('\n\n  a  \n b \n\nc') == 'a b' and rs.subject_of('') == '' and len(rs.subject_of('x' * 9000)) == rs.MAX_SUBJECT
real = rs.git
rs.git = lambda r, *a, **k: (0, '') if a[:1] == ('log',) else real(r, *a, **k)
for path in ('charts/*/Chart.yaml', 'charts/chaos-a/Chart.yaml'):
    try:
        rs.history(root, path)
        ok = False
    except SystemExit as e:
        ok = ok and e.code == 2
print('ok' if ok else 'not ok')
PY
)
check "[[ '$LLK' == ok ]]" "L-l: the walk that is empty although the path exists at HEAD is exit 2 (glob and one chart); L-k: a line of white space ends the subject, the subject is cut"
# M1: a commit that exits 1 after it moved HEAD is a commit that exists: it is undone; when that undo fails too, the status is 3 and nothing is put back
setup
FAKE_GIT_COMMIT_EXIT1=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o22a" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' && -z \"\$(G diff --cached --name-only)\" && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'git commit failed but HEAD moved' '$W/o22a' && ! grep -q 'put-object' '$W/aws.log'" "FU1: a commit that fails after HEAD moved is undone, nothing is committed, nothing is uploaded (rc=$rc)"
setup
FAKE_GIT_COMMIT_EXIT1=1 FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o22b" 2>&1; rc=$?
check "[[ $rc -eq 3 && \"\$(G log --format=%s -1)\" == '[chart/chaos-a]'* && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]] && grep -q 'could not be undone: STOP' '$W/o22b' && ! grep -q 'bump not committed' '$W/o22b'" "FU1: a commit that failed after HEAD moved and cannot be undone is status 3, repo-release is not put back (rc=$rc)"
# M2: status 3 stops a run of several charts: no other chart is bumped, committed, packaged or uploaded on top of the commit that could not be undone
setup
mkdir -p "$W/repo/.git/hooks"
cat > "$W/repo/.git/hooks/commit-msg" <<'HOOK'
#!/bin/sh
case "$(head -1 "$1")" in "[chart/chaos-a]"*) sed -i '1s/^/T-6 /' "$1";; esac
HOOK
chmod +x "$W/repo/.git/hooks/commit-msg"
FAKE_GIT_RESET_FAIL=1 wave all > "$W/o22c" 2>&1; rc=$?
check "[[ $rc -eq 3 && \"\$(G log --format=%s -1)\" == 'T-6 [chart/chaos-a]'* && \"\$(G log --format=%s | grep -c ' → 21.3.2 ')\" -eq 1 ]] && grep -q 'STOP: a release commit of chaos-a could not be undone' '$W/o22c' && ! grep -q 'put-object' '$W/aws.log'" "FU1: a release commit that cannot be undone stops the run of the wave: no other chart is released on top of it (rc=$rc)"
rm -f "$W/repo/.git/hooks/commit-msg"
# S2: a pre-commit hook that rewrites another line of Chart.yaml in the index (appVersion) leaves the subject and the version alone: the commit must hold what the working tree has
setup
mkdir -p "$W/repo/.git/hooks"
cat > "$W/repo/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
blob=$(git show :charts/chaos-a/Chart.yaml | sed 's/^appVersion: "1"$/appVersion: "666"/' | git hash-object -w --stdin) || exit 1
git update-index --cacheinfo 100644,$blob,charts/chaos-a/Chart.yaml
HOOK
chmod +x "$W/repo/.git/hooks/pre-commit"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o22d" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'does not hold what the working tree has' '$W/o22d' && ! grep -q 'put-object' '$W/aws.log'" "FU1: a pre-commit hook that rewrites the appVersion in the index stops the release, the commit is undone (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"
# L1: a symbolic link in place of Chart.yaml has the type of a blob and the mode 120000: it is not a file either
setup
LNK=$(printf 'somewhere' | "$REALGIT" -C "$W/repo" hash-object -w --stdin)
G update-index --add --cacheinfo "120000,$LNK,charts/chaos-a/Chart.yaml"
G commit -q -m "a symbolic link in place of Chart.yaml"
RS status > "$W/o22e" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is not a file (it is a symbolic link)' '$W/o22e' && ! grep -q Traceback '$W/o22e'" "FU1: a symbolic link in place of Chart.yaml at HEAD is exit 2 (rc=$rc)"
# L3: a Chart.yaml whose blob is missing from a partial clone is not "no Chart.yaml": the charts at HEAD are exit 2, not an empty list; a broken tag is exit 2, not a free version
setup
G config uploadpack.allowFilter true
rm -rf "$W/partial2"; "$REALGIT" clone -q --filter=blob:none --no-checkout "file://$W/repo" "$W/partial2" > /dev/null 2>&1; mkdir -p "$W/partial2/charts"
check "! GIT_NO_LAZY_FETCH=1 \"$REALGIT\" -C '$W/partial2' cat-file -e HEAD:charts/chaos-a/Chart.yaml 2> /dev/null && [[ -n \"\$(\"$REALGIT\" -C '$W/partial2' ls-tree HEAD charts/chaos-a/Chart.yaml)\" ]]" "FU1: the premise, the blob of Chart.yaml is missing from the partial clone and the tree entry is there"
FUC=$(python3 -I - "$W/partial2" "$W/repo" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[2] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
rs.config = lambda *a, **k: ''
names = rs.charts(sys.argv[1])
try:
    rs.chart_doc(sys.argv[1], 'chaos-a')
    print('not ok: read')
except SystemExit as e:
    print('ok' if e.code == 2 and 'chaos-a' in names else 'not ok: %s %r' % (e.code, names))
PY
)
check "[[ '$FUC' == ok ]]" "FU1: a Chart.yaml whose blob is missing is still a chart (its entry is in the tree) and it is exit 2 when it is read, never a chart that is not there ($FUC)"
setup
printf 'garbage\n' > "$W/repo/.git/refs/tags/21.3.9"
RS status > "$W/o22f" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'cannot list the tags' '$W/o22f'" "FU1: a broken tag is exit 2, the next free version is not printed (rc=$rc)"
# L5: the release commit of a chart always changes something: nothing to commit is a refusal there, and stays 0 for the other commits
setup
RELEASE_COMMIT_READBACK=yes run gitCommitPaths "[chart/chaos-a] 21.3.1 → 21.3.2 : x" charts/chaos-a/README.md > "$W/o22g" 2>&1; rc=$?
run gitCommitPaths "[docs] x" charts/chaos-a/README.md > "$W/o22h" 2>&1; rc2=$?
check "[[ $rc -ne 0 && $rc2 -eq 0 ]] && grep -q 'nothing to commit: the release commit is not made' '$W/o22g'" "FU1: nothing to commit is a refusal for the release commit of a chart, and 0 for any other commit (rc=$rc, $rc2)"
# M1, the repro of the review: a git that fails on --no-renames (the listing of the files of the new commit) and on reset: the status is 3, the commit stays, nothing is put back
setup
FAKE_GIT_NORENAMES_FAIL=1 FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o23a" 2>&1; rc=$?
check "[[ $rc -eq 3 && \"\$(G log --format=%s -1)\" == '[chart/chaos-a]'* && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.2 ]] && grep -q 'could not be undone: STOP' '$W/o23a' && ! grep -q 'bump not committed' '$W/o23a' && ! grep -q 'put-object' '$W/aws.log'" "FU1: a git that fails on --no-renames and on reset is status 3, the commit stays, nothing is uploaded (rc=$rc)"
# the read-back verb: a version that only starts with the one of the subject, the wrong version, one argument, a chart name that is not a name, and the reading of Chart.yaml by object name
setup
mkdir -p "$W/repo/.git/hooks"
cat > "$W/repo/.git/hooks/pre-commit" <<'HOOK'
#!/bin/sh
blob=$(git show :charts/chaos-a/Chart.yaml | sed 's/^version: 21.3.2$/version: 21.3.20/' | git hash-object -w --stdin) || exit 1
git update-index --cacheinfo 100644,$blob,charts/chaos-a/Chart.yaml
HOOK
chmod +x "$W/repo/.git/hooks/pre-commit"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o23b" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G log --format=%s -1)\" == 'change every chart' ]] && grep -q 'does not hold what the working tree has' '$W/o23b'" "FU1: a hook that rewrites 21.3.2 to 21.3.20 stops the release (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"
failed_single
MSG=$(G log -1 --format=%B)
RS head-subject-is chaos-a 21.3.2 "$MSG" > "$W/o23c" 2>&1; rc0=$?
RS head-subject-is chaos-a 21.3.3 "$MSG" > "$W/o23c" 2>&1; rc1=$?
RS head-subject-is "$MSG" > "$W/o23d" 2>&1; rc2=$?
RS head-subject-is ../chaos-a 21.3.2 "$MSG" > "$W/o23e" 2>&1; rc3=$?
check "[[ $rc0 -eq 0 && $rc1 -eq 1 && $rc2 -eq 2 && $rc3 -eq 2 ]]" "FU1: head-subject-is: the right subject and version 0, the right subject and another version 1, one argument 2, a chart name that is not a name 2 (rc=$rc0 $rc1 $rc2 $rc3)"
FPC=$(python3 -I - "$W/repo" <<'PY'
import importlib.util, sys, re
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
real = rs.git; calls = []
def rec(r, *a, **k):
    calls.append(a); return real(r, *a, **k)
rs.git = rec
rs.chart_yaml_blob(sys.argv[1], 'HEAD:charts/chaos-a/Chart.yaml', 'x')
cf = [a for a in calls if 'cat-file' in a]
lt = [a for a in calls if 'ls-tree' in a]
ok = not any('show' in a for a in calls) and len(lt) == 1 and len(cf) == 2 and all(re.fullmatch(r'[0-9a-f]{40}', a[-1]) for a in cf)
print('ok' if ok else 'not ok %r' % (calls,))
PY
)
check "[[ '$FPC' == ok ]]" "FU1: chart_yaml_blob reads the tree entry once, then the size and the bytes of that object name, never git show ($FPC)"
# M2, the run without a group (the charts changed since the last tag): the same stop
setup
mkdir -p "$W/repo/.git/hooks"
cat > "$W/repo/.git/hooks/commit-msg" <<'HOOK'
#!/bin/sh
case "$(head -1 "$1")" in "[chart/chaos] "*) sed -i '1s/^/T-6 /' "$1";; esac
HOOK
chmod +x "$W/repo/.git/hooks/commit-msg"
FAKE_GIT_RESET_FAIL=1 VERSION=21.3.2 DESC="the run" run routerReleaseChartsOnly > "$W/o24a" 2>&1; rc=$?
check "[[ $rc -eq 3 && \"\$(G log --format=%s -1)\" == 'T-6 [chart/chaos] '* && \"\$(G log --format=%s | grep -c ' → 21.3.2 ')\" -eq 1 ]] && grep -q 'STOP: a release commit of chaos could not be undone' '$W/o24a' && ! grep -q 'put-object' '$W/aws.log'" "FU1: the same stop in a run without a group: no other chart is released on top of the commit that could not be undone (rc=$rc)"
rm -f "$W/repo/.git/hooks/commit-msg"
# M1: the soft reset works and the mixed one fails: HEAD is back, the files of the commit are staged, nothing is committed, and the printed recovery leaves the tree clean
setup
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\nsed -i "1s/^/TICKET-5 /" "$1"\n' > "$W/repo/.git/hooks/commit-msg"; chmod +x "$W/repo/.git/hooks/commit-msg"
FAKE_GIT_RESET_MIXED_FAIL=1 VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o24b" 2>&1; rc=$?
check "[[ $rc -eq 1 && \"\$(G log --format=%s -1)\" == 'change every chart' && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'HEAD is back, the files of the commit are still staged' '$W/o24b' && grep -q 'git checkout HEAD -- charts/chaos-a/Chart.yaml' '$W/o24b'" "FU1: a mixed reset that fails after the soft one: HEAD is back, nothing is committed, the recovery is printed (rc=$rc)"
G checkout -q HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md .tools/repo-release
check "[[ -z \"\$(G status --porcelain)\" ]] && grep -q 'git checkout HEAD -- charts/chaos-a/Chart.yaml charts/chaos-a/README.md docs/charts/chaos-a.md .tools/repo-release' '$W/o24b'" "FU1: and the printed command, with .tools/repo-release that the single-chart release closes, leaves the tree clean after it"
rm -f "$W/repo/.git/hooks/commit-msg"
# MF1 (security review, 2026-12-21): a clean filter does not hide a difference: the commit holds the raw bytes of the working tree, not clean(working tree)
G config filter.evil.clean "sed 's/^appVersion: .*/appVersion: \"666\"/'"
printf 'charts/chaos-a/Chart.yaml filter=evil\n' >> "$W/repo/.git/info/attributes"
printf 'apiVersion: v2\nname: chaos-a\ndescription: test\ntype: application\nversion: 21.3.2\nappVersion: "1"\n' > "$W/repo/charts/chaos-a/Chart.yaml"
head0=$(G rev-parse HEAD)
run gitCommitPaths "[chart/chaos-a] 21.3.1 → 21.3.2 : clean filter" charts/chaos-a/Chart.yaml > "$W/o_mf1" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == '$head0' ]] && grep -q 'does not hold what the working tree has' '$W/o_mf1'" "MF1: a clean filter that rewrites appVersion on add: the commit is refused and undone, the raw working file is what is compared (rc=$rc)"
G config --unset filter.evil.clean
sed -i '/filter=evil/d' "$W/repo/.git/info/attributes"
G checkout -q -- charts/chaos-a/Chart.yaml
# MF1: a CRLF file that core.autocrlf converts is refused (fails closed): its raw bytes differ from the commit
G config core.autocrlf true
printf 'apiVersion: v2\r\nname: chaos-a\r\ndescription: test\r\ntype: application\r\nversion: 21.3.2\r\nappVersion: "1"\r\n' > "$W/repo/charts/chaos-a/Chart.yaml"
head0=$(G rev-parse HEAD)
run gitCommitPaths "[chart/chaos-a] 21.3.1 → 21.3.2 : crlf" charts/chaos-a/Chart.yaml > "$W/o_crlf" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == '$head0' ]] && grep -q 'does not hold what the working tree has' '$W/o_crlf'" "MF1: a CRLF file that core.autocrlf converts is refused, undone (fails closed) (rc=$rc)"
G config --unset core.autocrlf
G checkout -q -- charts/chaos-a/Chart.yaml
# FU2 (F06, F07, F13): the executable bit is compared. A hook that makes a release file executable (update-index --chmod=+x) leaves a commit with 100755 while the
# working file is not executable: refused and undone. A hook that clears the bit (--chmod=-x) on an executable file: refused and undone. A file that is executable on
# disk and is committed as 100755 is released (the positive case)
setup
printf 'apiVersion: v2\nname: chaos-a\ndescription: test\ntype: application\nversion: 21.3.2\nappVersion: "1"\n' > "$W/repo/charts/chaos-a/Chart.yaml"
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\ngit update-index --chmod=+x charts/chaos-a/Chart.yaml\n' > "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/.git/hooks/pre-commit"
head0=$(G rev-parse HEAD)
run gitCommitPaths "[chart/chaos-a] 21.3.1 → 21.3.2 : mode up" charts/chaos-a/Chart.yaml > "$W/o_mode1" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == '$head0' ]] && grep -q 'does not hold what the working tree has' '$W/o_mode1'" "FU2 mode: a hook that makes a release file executable (update-index --chmod=+x) is refused and undone (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/charts/chaos-a/Chart.yaml"
run gitCommitPaths "[chart/chaos-a] 21.3.1 → 21.3.2 : executable" charts/chaos-a/Chart.yaml > "$W/o_mode2" 2>&1; rc=$?
check "[[ $rc -eq 0 && \"\$(G ls-tree HEAD charts/chaos-a/Chart.yaml | cut -c1-6)\" == 100755 ]]" "FU2 mode: a release file that is executable on disk is committed as 100755 and released (rc=$rc)"
printf 'apiVersion: v2\nname: chaos-a\ndescription: test\ntype: application\nversion: 21.3.3\nappVersion: "1"\n' > "$W/repo/charts/chaos-a/Chart.yaml"
mkdir -p "$W/repo/.git/hooks"; printf '#!/bin/sh\ngit update-index --chmod=-x charts/chaos-a/Chart.yaml\n' > "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/.git/hooks/pre-commit"
head1=$(G rev-parse HEAD)
run gitCommitPaths "[chart/chaos-a] 21.3.2 → 21.3.3 : mode down" charts/chaos-a/Chart.yaml > "$W/o_mode3" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(G rev-parse HEAD)\" == '$head1' ]] && grep -q 'does not hold what the working tree has' '$W/o_mode3'" "FU2 mode: a hook that clears the executable bit of an executable release file is refused and undone (rc=$rc)"
rm -f "$W/repo/.git/hooks/pre-commit"

# FU1 lows: a git that fails to list the tree (the check of an empty walk) or the tags (the bound of the search of a free version) is exit 2, never a smaller answer
setup
FUL=$(python3 -I - "$W/repo" <<'PY'
import importlib.util, io, contextlib, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
root = sys.argv[1]
real = rs.git
ok = True
rs.git = lambda r, *a, **k: (0, '') if a[:1] == ('log',) else (1, '') if a[:1] == ('ls-tree',) else real(r, *a, **k)
try:
    rs.history(root, 'charts/*/Chart.yaml')
    ok = False
except SystemExit as e:
    ok = ok and e.code == 2
print('ok' if ok else 'not ok')
PY
)
check "[[ '$FUL' == ok ]]" "FU1: a git that fails for ls-tree (the check of an empty walk) is exit 2"
printf '#!/usr/bin/env bash
for a in "$@"; do [[ "$a" == "$FAIL_SUB" ]] && exit 1; done
exec "$REALGIT_FOR_WRAPPER" "$@"
' > "$W/gitw.sh"; chmod +x "$W/gitw.sh"
FUL2=$(FAIL_SUB=for-each-ref REALGIT_FOR_WRAPPER="$REALGIT" python3 -I - "$W/repo" "$W/gitw.sh" <<'PY'
import importlib.util, io, contextlib, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
rs.GIT = [sys.argv[2]] + rs.GIT[1:]
try:
    with contextlib.redirect_stdout(io.StringIO()):
        rs.cmd_status(sys.argv[1])
    print('not ok')
except SystemExit as e:
    print('ok' if e.code == 2 else 'not ok')
PY
)
check "[[ '$FUL2' == ok ]]" "FU1: a git that fails for for-each-ref (the tags of the search of a free version) is exit 2"
# FU1, log.follow (lens C of the security review): a chart deleted and recreated by the rename of another one; with log.follow=true in the configuration of the user the walk of the new chart
# follows the old one and the failed release commit leaves it (the version would be free again). The tool pins log.follow=false.
failed_single
G rm -q -r charts/chaos-a; rm -rf "$W/repo/charts/chaos-a"; G commit -q -m "remove chaos-a"
G mv charts/chaos-b charts/chaos-a; sed -i 's/^name: chaos-b$/name: chaos-a/' "$CHA"; G commit -q -am "chaos-a again, from chaos-b"
"$REALGIT" config --global log.follow true
check "[[ \"\$(G log --format=%s -- charts/chaos-a/Chart.yaml | grep -c '21.3.1 → 21.3.2')\" -eq 0 ]]" "FU1: the premise, with log.follow the release commit of chaos-a is not in its walk"
RS version-used --chart chaos-a --version 21.3.2 > "$W/o21a" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -qx used '$W/o21a'" "FU1: with log.follow=true a chart deleted and recreated by a rename keeps its failed release 21.3.2 used (rc=$rc)"
"$REALGIT" config --global --unset log.follow
# FU1, the bound of the search of a free version (lens C): a version_used that never says free ends in exit 2, never a loop
setup
FUB=$(timeout 60 python3 -I - "$W/repo" 2>/dev/null <<'PY'
import importlib.util, sys, signal
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
rs.version_used = lambda *a, **k: True
signal.alarm(20)
try:
    import io, contextlib
    with contextlib.redirect_stdout(io.StringIO()): rs.cmd_status(sys.argv[1])
    print('not ok')
except SystemExit as e:
    print('ok' if e.code == 2 else 'not ok')
PY
)
check "[[ '$FUB' == ok ]]" "FU1: a version_used that never says free ends the search of the next version in exit 2, never a loop"
# SF11: make status prints the WHOLE open-batch line too: a batch of 16 charts of the first wave (14 new charts, cluster-rbac, cluster-solo), none cut
setup
for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14; do
  c=cluster-y$i
  mkdir -p "$W/repo/charts/$c/templates"
  printf 'apiVersion: v2\nname: %s\ndescription: test\ntype: application\nversion: 21.3.1\nappVersion: "1"\n' "$c" > "$W/repo/charts/$c/Chart.yaml"
  printf '# %s\n\n## History\n\n| Release | Date | Description |\n| ------- | ---- | ----------- |\n| 21.3.1 | 2026-01-01 | Create chart %s |\n' "$c" "$c" > "$W/repo/charts/$c/README.md"
  echo "key: value" > "$W/repo/charts/$c/values.yaml"; cp "$W/repo/charts/$c/README.md" "$W/repo/docs/charts/$c.md"
done
G add -A; G commit -q -m "fourteen more charts of the first wave"
wave cluster > "$W/o19i" 2>&1; rc=$?
RS status > "$W/o19i2" 2>&1; rc2=$?
check "[[ $rc2 -eq 0 ]] && [[ \"\$(grep '^open-batch:' '$W/o19i2' | tr ',' '\n' | grep -c 'cluster-')\" -ge 14 ]] && grep -q 'cluster-y14 21.3.2' <(grep '^open-batch:' '$W/o19i2') && ! grep -q '\.\.\.' <(grep '^open-batch:' '$W/o19i2')" "SF11: status prints every row of the open batch, none cut (wave rc=$rc, status rc=$rc2)"
# K-m03 of the security review (lens C): a commit of 64 MB in the history of a Chart.yaml, and a Chart.yaml of 64 MB at a confirmed release commit: the tool never holds them (the peak memory
# of the verb, run in this process, is under 40 MB; measured on this host: about 18 MB for the tool, 214 MB for a reader that keeps the whole object)
peak_kb() {   # peak_kb VERB: the peak resident memory of release-status.py ROOT VERB, in KB
  python3 -I -c '
import resource, runpy, sys, io, contextlib
sys.argv = [sys.argv[1], sys.argv[2], sys.argv[3]]
with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
    try:
        runpy.run_path(sys.argv[0], run_name="__main__")
    except SystemExit:
        pass
print(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss)' "$W/repo/.tools/release-status.py" "$W/repo" "$1"
}
setup
python3 -I -c 'import sys; open(sys.argv[1], "w").write("[docs] a 64 MB message\n\n" + ("z" * 1023 + "\n") * 65536)' "$W/huge.txt"
echo "# c" >> "$CHA"; G commit -q -a -F "$W/huge.txt"
peak=$(peak_kb unpublished)
RS unpublished > "$W/o19j" 2>&1; rc=$?
check "[[ $peak -lt 40000 && $rc -eq 0 ]]" "K-m03: the peak memory of the tool stays under 40 MB with a commit of 64 MB in the history of a Chart.yaml (peak=${peak} KB, rc=$rc)"
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
python3 -I -c 'import sys; open(sys.argv[1], "w").write("apiVersion: v2\nname: chaos-a\nversion: 21.3.3\n" + ("# " + "z" * 1021 + "\n") * 65536)' "$CHA"
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : a Chart.yaml of 64 MB"
peak=$(peak_kb unpublished)
RS unpublished > "$W/o19k" 2>&1; rc=$?
check "[[ $peak -lt 40000 && $rc -eq 2 ]] && grep -q 'is larger than 262144 bytes' '$W/o19k'" "SF8: a Chart.yaml of 64 MB at a release commit is not read: exit 2 and a peak memory under 40 MB (peak=${peak} KB, rc=$rc)"
# SF1: a partial clone does not fetch a missing object: the tool does not use the network (the premise: the clone has blobs missing)
failed_single
echo "# a later edit, so that the blob of the release commit is not the one of the head" >> "$CHA"; G commit -q -am "[docs] a later edit of Chart.yaml"
G config uploadpack.allowFilter true
rm -rf "$W/partial"; "$REALGIT" clone -q --filter=blob:none "file://$W/repo" "$W/partial" > /dev/null 2>&1
check "[[ -n \"\$(\"$REALGIT\" -C '$W/partial' rev-list --objects --missing=print --all | grep '^?')\" ]]" "SF1: the premise, the partial clone lacks blobs of its history"
python3 -I "$W/partial/.tools/release-status.py" "$W/partial" unpublished > "$W/o18f" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && ! grep -q Traceback '$W/o18f'" "SF1: a missing object of a partial clone is exit 2, it is not fetched (rc=$rc)"
GIT_NO_LAZY_FETCH=0 python3 -I "$W/partial/.tools/release-status.py" "$W/partial" unpublished > "$W/o18g" 2>&1; rc=$?
check "[[ $rc -eq 2 ]]" "SF1: GIT_NO_LAZY_FETCH=0 in the environment of the caller does not turn it back on (rc=$rc)"
# SF2 (M13): the walk of ONE chart reads the merges too: a release on a side branch, reverted there, merged with --no-ff, is still a used version
setup
BR=$(G rev-parse --abbrev-ref HEAD)
G checkout -q -b side
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$CHA"; echo 21.3.2 > "$W/repo/.tools/repo-release"
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.2 : a release on a side branch"
G revert --no-edit HEAD > /dev/null 2>&1
G checkout -q "$BR"
echo "# main" >> "$W/repo/charts/chaos-b/values.yaml"; G commit -q -am "[docs] a commit on the main branch"
G merge -q --no-ff -m "merge the side branch" side > /dev/null 2>&1
check "[[ \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(G log --format=%s -- charts/chaos-a/Chart.yaml | grep -c 'chart/chaos-a')\" -eq 0 ]]" "M13: the premise, the default history of the merge does not show the release commit of the side branch"
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18h" 2>&1
check "grep -qx used '$W/o18h'" "M13: the version of a release that was made and reverted on a side branch, then merged, is used (the walk of one chart keeps the merges)"
# M13b: the same with a merge that takes the tree of the side without the release (git merge -s ours): the default history of the chart follows the side, the release commit is on the other parent
walks_agree() {   # walks_agree CHART: the walk of one chart and the walk of every chart see the same release commits of the chart
  python3 -I - "$W/repo" "$1" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('rs', sys.argv[1] + '/.tools/release-status.py')
rs = importlib.util.module_from_spec(spec); spec.loader.exec_module(rs)
root, name = sys.argv[1:3]
one = rs.release_rows(rs.history(root, 'charts/%s/Chart.yaml' % name)).get(name, [])
every = rs.release_commits(root).get(name, [])
print('agree' if one and one == every else 'differ %r %r' % (one, every))
PY
}
setup
BR=$(G rev-parse --abbrev-ref HEAD)
G checkout -q -b side2
G checkout -q "$BR"
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$CHA"; echo 21.3.2 > "$W/repo/.tools/repo-release"
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.2 : a release on the main branch"
G checkout -q side2
G merge -q -s ours --no-ff -m "merge the main branch, taking nothing of it" "$BR" > /dev/null 2>&1
check "[[ \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(G log --format=%s -- charts/chaos-a/Chart.yaml | grep -c 'chart/chaos-a')\" -eq 0 ]]" "M13b: the premise, after merge -s ours the default history of the chart does not show the release commit (the chart is at 21.3.1)"
RS version-used --chart chaos-a --version 21.3.2 > "$W/o18h2" 2>&1
check "grep -qx used '$W/o18h2'" "M13b: the version of a release that a merge -s ours dropped from the tree is used"
check "[[ \"\$(walks_agree chaos-a)\" == agree ]]" "M13b: the walk of one chart and the walk of every chart see the same release commits"
G checkout -q -B "$BR"   # the release runs on the work branch: it is now the merge
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o18h3" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 ]] && grep -q 'a release commit of the chart already set this version' '$W/o18h3'" "M13b: a single release at that version is refused before the bump (rc=$rc)"
# V06: through version-used itself, a version above AND a version below a used one stay free (the exact version only)
RS version-used --chart chaos-a --version 21.3.1 > "$W/o18h4" 2>&1
RS version-used --chart chaos-a --version 21.3.3 > "$W/o18h5" 2>&1
check "[[ -z \"\$(cat '$W/o18h4')\" && -z \"\$(cat '$W/o18h5')\" ]] && grep -qx used '$W/o18h2'" "V06: version-used prints nothing for 21.3.1 (below) and 21.3.3 (above) while 21.3.2 is used"
# the walks agree after a release on a side branch that was reverted and merged (M13)
setup
BR=$(G rev-parse --abbrev-ref HEAD)
G checkout -q -b side3
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$CHA"; echo 21.3.2 > "$W/repo/.tools/repo-release"
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.2 : a release on a side branch"
G revert --no-edit HEAD > /dev/null 2>&1
G checkout -q "$BR"; echo "# main" >> "$W/repo/charts/chaos-b/values.yaml"; G commit -q -am "[docs] main"
G merge -q --no-ff -m "merge side3" side3 > /dev/null 2>&1
check "[[ \"\$(walks_agree chaos-a)\" == agree ]]" "M13: the walk of one chart and the walk of every chart see the same release commits after a merge of a reverted side release"
# SF2 (M9): the cli stops when the release commits of the chart cannot be read: a commit of the chart changed Chart.yaml to a file that does not parse, fixed since
setup
printf 'version: [\n' > "$CHA"; G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : a Chart.yaml that does not parse"
G checkout -q HEAD~1 -- charts/chaos-a/Chart.yaml; G commit -q -am "[docs] chaos-a Chart.yaml fixed"
check "[[ \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]]" "M9: the premise, the chart is at 21.3.1 again and repo-release did not move"
VERSION=21.3.3 run routerChartRelease chaos-a > "$W/o18i" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'the release commits of the chart cannot be read: nothing bumped' '$W/o18i'" "M9: a release at the version of a commit that does not parse stops before the bump (rc=$rc)"
# L-c: a Chart.yaml of a release commit that is an alias bomb, or larger than 256 KB, does not hang the tool
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
python3 -I - "$CHA" <<'PY'
import sys
lines = ['l0: &l0 [x, x, x, x]']
for i in range(1, 40):
    lines.append('l%d: &l%d [*l%d, *l%d, *l%d, *l%d]' % (i, i, i - 1, i - 1, i - 1, i - 1))
open(sys.argv[1], 'w').write('apiVersion: v2\nname: chaos-a\n' + '\n'.join(lines) + '\nversion: *l39\n')
PY
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : an alias bomb"
timeout 60 python3 -I "$W/repo/.tools/release-status.py" "$W/repo" unpublished > "$W/o18j" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! grep -q chaos-a '$W/o18j'" "L-c: a version that is an anchored list is not expanded (no hang), the commit is not a release (rc=$rc)"
setup
echo 21.3.9 > "$W/repo/.tools/repo-release"; G commit -q -am "repo-release"
python3 -I - "$CHA" <<'PY'
import sys
open(sys.argv[1], 'w').write('apiVersion: v2\nname: chaos-a\nversion: 21.3.3\n' + '# pad\n' * 60000)
PY
G commit -q -am "[chart/chaos-a] 21.3.1 → 21.3.3 : a Chart.yaml larger than 256 KB"
timeout 60 python3 -I "$W/repo/.tools/release-status.py" "$W/repo" unpublished > "$W/o18k" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'is larger than 262144 bytes' '$W/o18k'" "L-c: a Chart.yaml of a release commit larger than 256 KB is exit 2, not parsed (rc=$rc)"
# SF3: the docstring of unpublished says what a revert does (it puts repo-release back too, so nothing is listed), not that the listing stays
check "grep -q 'that revert also reverts' '$W/repo/.tools/release-status.py' && grep -q 'the listing stays only when the revert leaves .tools/repo-release alone' '$W/repo/.tools/release-status.py' && ! grep -q 'the listing stays, and the version is not used again' '$W/repo/.tools/release-status.py'" "SF3: the docstring of unpublished says what a revert of a release commit does"
# L1: no leading zero in a version that the cli reads
setup
for v in 21.3.010 021.3.9 21.03.9; do
  run releaseVersionFree "$v" > "$W/o17l" 2>&1; rc=$?
  check "[[ $rc -ne 0 ]] && grep -q 'no leading zero' '$W/o17l'" "L1: the version $v is not a version (rc=$rc)"
done
# D3: the advice for a missing mirror directory says mkdir
setup
rm -rf "$W/repo/.reposync/21"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o17m" 2>&1
check "grep -q 'the owner creates it with mkdir: make sync-pull does not create the directory of a new line' '$W/o17m'" "D3: the missing directory of the line is to be created with mkdir, make sync-pull does not create it"
# S3: a shallow clone is refused
setup
rm -rf "$W/shallow"; "$REALGIT" clone -q --depth 1 "file://$W/repo" "$W/shallow" > /dev/null 2>&1
python3 -I "$W/shallow/.tools/release-status.py" "$W/shallow" unpublished > "$W/o16t" 2>&1; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'shallow clone' '$W/o16t'" "S3: a shallow clone is exit 2, it does not answer that nothing was released (rc=$rc)"
# the way out named by the message of the orphan check
setup
sed -i 's/^version: 21.3.1$/version: 21.3.2/' "$W/repo/charts/cluster-solo/Chart.yaml"; G commit -q -am "[chart/cluster-solo] 21.3.1 → 21.3.2 : a release that did not write repo-release"
RS open-batch > "$W/o16p" 2>&1
check "grep -q 'at the highest version that is released (CLAUDE.md, Abandoning a batch), then publishes what is not published yet' '$W/o16p'" "the orphan message names the highest RELEASED version and the publish that follows"
check "grep -q 'a revert of a RELEASE commit leaves it in the history and does not make its version free' '$W/o16p'" "A1: and it says that a revert of a release commit does not remove it (the old advice was to revert)"
check "grep -q 'a release commit is never reverted, the chart is released again at a new version' '$W/o16p'" "SF4: and that a release commit is never reverted: a half published version would be listed by nothing"

# K5: the four names of the mirror are looked at before anything is bumped, on every path
setup
mkdir -p "$W/repo/.reposync/21" "$W/repo/.reposync/stable"; : > "$W/repo/.reposync/stable/project-21.3.2.tgz.prov"
GROUP=core VERSION=21.3.2 DESC=t run routerReleaseChartsOnly > "$W/o16f" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of project)\" == 21.3.1 ]] && grep -q 'has no release commit at 21.3.2, but .*stable/project-21.3.2.tgz.prov is in the mirror' '$W/o16f'" "K5: a stray .prov in stable on the wave path stops the chart before the bump (rc=$rc)"
setup
mkdir -p "$W/repo/.reposync/21" "$W/repo/.reposync/stable"; : > "$W/repo/.reposync/21/cluster-solo-21.3.2.tgz.prov"
VERSION=21.3.2 run routerReleaseChartsOnly > "$W/o16g" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of cluster-solo)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'cluster-solo: .*21/cluster-solo-21.3.2.tgz.prov is in the mirror' '$W/o16g'" "K5: a stray .prov of the line on the plain path stops the chart before the bump (rc=$rc)"
setup
mkdir -p "$W/repo/.reposync/21" "$W/repo/.reposync/stable"; : > "$W/repo/.reposync/stable/chaos-a-21.3.2.tgz"
VERSION=21.3.2 run routerChartRelease chaos-a > "$W/o16h" 2>&1; rc=$?
check "[[ $rc -ne 0 && \"\$(version_of chaos-a)\" == 21.3.1 && \"\$(cat '$W/repo/.tools/repo-release')\" == 21.3.1 ]] && grep -q 'stable/chaos-a-21.3.2.tgz is in the mirror, and the chart has no release commit at that version: nothing bumped' '$W/o16h'" "K5: a stray package in stable stops a single-chart release before the bump, the version is not spent (rc=$rc)"

# 12. the legacy path takes nothing from the environment
setup
check "[[ \"\$(GROUP=cluster run chartListToRelease | names)\" == '$(echo $CHARTS | tr ' ' '\n' | sort | tr '\n' ' ')' ]]" "GROUP=cluster in the environment selects nothing: the legacy path releases every changed chart, as before"
RELEASE_PLAN="project 21.3.9" RELEASE_BATCH_RUN=1 run bash -c 'source .tools/cli >/dev/null 2>&1; echo "[$RELEASE_PLAN][$RELEASE_BATCH_RUN]"' > "$W/o12" 2>&1
check "grep -q '^\[\]\[\]\$' '$W/o12'" "RELEASE_PLAN and RELEASE_BATCH_RUN exported by the caller are dropped when the cli is loaded"

check "grep -q 'each chart is released one version above its highest dependency released in the same batch, and at V when it has none' '$ROOT/CLAUDE.md' && grep -q 'a full release has 3 waves' '$ROOT/CLAUDE.md' && grep -q '3 versions and 3 publications' '$ROOT/CLAUDE.md' && ! grep -q 'dependent or not' '$ROOT/CLAUDE.md' '$ROOT/docs/adr/0014-version-scheme-and-release-lines.md'" "CLAUDE.md states the rule of the waves and the number of waves and publications on the real tree, and no trace of the abandoned strict rule"
check "grep -q 'release-type' '$ROOT/docs/adr/0014-version-scheme-and-release-lines.md' && ! grep -q 'release-class' '$ROOT/docs/adr/0014-version-scheme-and-release-lines.md' && ! grep -q 'CLASS=' '$ROOT/docs/adr/0014-version-scheme-and-release-lines.md'" "ADR-0014 names the group release release-type and GROUP=, as the code does"
check "grep -q 'among the versions that are not above \`.tools/repo-release\`' '$ROOT/CLAUDE.md' && grep -q 'hides nothing below it' '$ROOT/CLAUDE.md' && grep -q 'only the charts changed since the last tag are examined' '$ROOT/CLAUDE.md' && grep -q 'a \`git revert\` of the release commit does not remove it from the history' '$ROOT/CLAUDE.md' && grep -q 'A release commit is never reverted' '$ROOT/CLAUDE.md' && grep -q 'refuses a half pair that its new index would add' '$ROOT/CLAUDE.md' && grep -q 'stops EVERY \`make publish\` that would add it' '$ROOT/CLAUDE.md' && grep -q 'The release commit is read back right after it is made' '$ROOT/CLAUDE.md' && grep -q 'the version is never used again' '$ROOT/CLAUDE.md' && grep -q 'make sync-pull\` does not create the directory of a new line' '$ROOT/CLAUDE.md' && grep -q 'none of the \`GIT_\*\` variables of the caller, no graft file, no commit-graph' '$ROOT/CLAUDE.md' && ! grep -q 'whatever the commits made since are' '$ROOT/CLAUDE.md'" "CLAUDE.md states the rule of the highest release at or below repo-release and its limits (the charts examined, the revert and the reuse of a version, the unparsable Chart.yaml, GIT_*, grafts, mkdir)"
check "grep -q 'to the highest version that is RELEASED (a release commit exists)' '$ROOT/CLAUDE.md' && ! grep -q 'released AND published' '$ROOT/CLAUDE.md' && ! grep -q 'puts the previous value back' '$ROOT/CLAUDE.md' && grep -q 'two files, one commit' '$ROOT/CLAUDE.md'" "CLAUDE.md: the abandon sets repo-release to the highest RELEASED version, a failed single-chart release restores nothing, release-close commits two files"
# 13. DL1b v5, the wave path, fail closed: a dependency vendored with bytes that the committed index does not record is refused. The dependent is not packaged
#     and nothing is uploaded; the check is the production one (vendor-verify.py), the fixture only vendors the bytes
setup
wave all > "$W/o13a" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "wave 0 of a fresh batch releases its five charts (rc=$rc)"
publish_all project cluster-rbac cluster-solo chaos-a chaos-b
reset_logs
FAKE_VENDOR_TAMPER=project-21.3.2 wave core > "$W/o13b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'differs from the digest' '$W/o13b' && ! grep -q 'helm package unifai' '$W/helm.log' && [[ \$(grep -c 'put-object' '$W/aws.log') -eq 0 ]]" "a vendored dependency that differs from the committed digest is refused on the wave path: nothing packaged, nothing uploaded (rc=$rc)"
echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
