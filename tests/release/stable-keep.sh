#!/usr/bin/env bash
# Tests (real stable-keep.py, index-guard.py, cli and cli-s3 with the real helm, a fake bucket, fake aws and curl, no network) of the
# keep-list of the stable index (owner decision of 2026-12-17): the rule, the reviewed list, and a publish that indexes the list only.
# Isolation as in the other release tests: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files /dev/null. Usage: tests/release/stable-keep.sh
set -uo pipefail
export LC_ALL=C
export FIXTURE_S3=yes FIXTURE_REAL_HELM=yes
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
command -v helm >/dev/null 2>&1 || { echo "FAIL helm is not installed"; exit 1; }
export FAKE_CURL_LOG="$W/curl.log"; : > "$FAKE_CURL_LOG"
KEEP="$ROOT/.tools/stable-keep.py" GUARD="$ROOT/.tools/index-guard.py"
B=$FAKE_S3_DIR/sx-helm-repository-prod
# pkg DIR CHART VERSION [DEP:VERSION ...]: a real chart package; MARK changes its bytes
pkg() {
  python3 -I - "$@" <<'PY'
import io, os, sys, tarfile
d, chart, version, deps = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
os.makedirs(d, exist_ok=True)
text = 'apiVersion: v2\nname: %s\nversion: %s\ntype: application\ndescription: test %s\n' % (chart, version, os.environ.get('MARK', ''))
if deps:
    text += 'dependencies:\n' + ''.join('- name: %s\n  version: %s\n  repository: https://example.invalid/21\n' % tuple(x.split(':')) for x in deps)
data = text.encode()
with tarfile.open(os.path.join(d, '%s-%s.tgz' % (chart, version)), 'w:gz') as t:
    info = tarfile.TarInfo('%s/Chart.yaml' % chart); info.size = len(data); info.mtime = 0
    t.addfile(info, io.BytesIO(data))
PY
}
# both DIR CHART VERSION [deps]: the same bytes in stable and in the directory of its major (as the release writes them)
both() { local m=$1; shift; pkg "$M/stable" "$@"; mkdir -p "$M/$m"; cp -p "$M/stable/$1-$2.tgz" "$M/$m/"; }
# suite_root DIR CHART:VERSION...: the La Suite root (chart suite) with one literal pin per argument (stable-keep requires SUITE_ROOT_PINS
# distinct pins; duplicates and comments do not count)
suite_root() { local d=$1 p; shift; mkdir -p "$d/charts/suite/templates"; for p in "$@"; do printf -- '- chart: %s\n  rev: %s\n' "${p%%:*}" "${p#*:}"; done > "$d/charts/suite/templates/root-applications.yaml"; }
PINS="$W/pinroot"; mkdir -p "$PINS/charts/cluster-argocd" "$PINS/charts/demo/examples/argocd"; suite_root "$PINS" a:21.3.1 base:21.3.5 base:21.3.6 lib:21.3.3
printf 'x:\n  source:\n    chart: other\n    targetRevision: 21.3.x\n' > "$PINS/charts/demo/examples/argocd/app.yaml"
printf 'apps:\n- name: a\n  source:\n    chart: '"'"'a'"'"'\n    rev: '"'"'21.3.1'"'"'\n' > "$PINS/charts/cluster-argocd/values-x.yaml"
keep() { python3 -I "$KEEP" "$M" --major 21 --recent 2 --majors "19" --pins "$PINS" "$@"; }
names() { grep -v '^#' | tr '\n' ' '; }

# 1. the rule
M="$W/mirror"; mkdir -p "$M/stable"
for v in 21.3.1 21.3.2 21.3.3; do both 21 a "$v"; done
both 21 a 21.3.4 old:21.3.1
for v in 21.3.1 21.3.2 21.3.3; do both 21 old "$v"; done
both 21 a 21.3.5 base:21.3.2
for v in 21.3.1 21.3.2 21.3.3 21.3.4 21.3.5 21.3.6; do both 21 base "$v"; done
rm -f "$M/stable/base-21.3.2.tgz" "$M/21/base-21.3.2.tgz"; both 21 base 21.3.2 lib:21.3.1
both 21 lib 21.3.1; both 21 lib 21.3.2; both 21 lib 21.3.3
both 20 a 20.1.8; both 20 a 20.1.9; both 19 a 19.2.1; both 19 a 19.2.0; both 18 a 18.1.1
pkg "$M/stable" z 14.1.1
out=$(keep | names)
check "[[ '$out' == 'a-19.2.1 a-20.1.9 a-21.3.1 a-21.3.4 a-21.3.5 base-21.3.2 base-21.3.5 base-21.3.6 lib-21.3.1 lib-21.3.2 lib-21.3.3 old-21.3.1 old-21.3.2 old-21.3.3 z-14.1.1 ' ]]" "the rule keeps the 2 latest of the major, the dependencies of every kept version, the second latest included (transitively), the latest of the old majors, the latest of each listed major, what no other index serves and a version pinned by a root (a-21.3.1): $out"
mv "$M/stable/old-21.3.1.tgz" "$W/old-21.3.1.tgz"
keep > /dev/null 2> "$W/dep1"; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'old-21.3.1 is needed by the list' '$W/dep1'" "a dependency of a kept version that stable lost (it is in the mirror of its major) stops the list, never silently dropped (rc=$rc)"
mv "$W/old-21.3.1.tgz" "$M/stable/old-21.3.1.tgz"
check "keep | grepq -qx 'old-21.3.1'" "the dependency of the second latest kept version (a-21.3.4 needs old-21.3.1) is kept, so every listed version is installable"
check "! keep | grepq -qE '^(a-21.3.2|a-21.3.3|a-18.1.1|a-20.1.8|a-19.2.0|base-21.3.4)\$'" "older versions, an unlisted major and a version superseded in its major are left out"
printf 'apps:\n- name: a\n  source:\n    chart: a\n    rev: 21.3.99\n' > "$PINS/charts/cluster-argocd/values-y.yaml"
keep > /dev/null 2> "$W/pin1"; rc=$?
check "[[ $rc -eq 2 ]] && grep -q 'a-21.3.99 is needed by the list (pinned by an Application' '$W/pin1'" "a pinned version that stable does not hold stops the list (rc=$rc)"
rm -f "$PINS/charts/cluster-argocd/values-y.yaml"
# the tombstone of cluster-argocd keeps its argocd_pins (the version the roots still run): stable-keep reads them, whatever the tombstone refuses
printf 'lasuiteMoved: true\nargocd_pins:\n  - chart: cluster-lasuite\n    rev: "21.3.474"\n' > "$PINS/charts/cluster-argocd/values-aoa-lasuite.yaml"
keep > /dev/null 2> "$W/tomb1"; rcT=$?
check "[[ $rcT -eq 2 ]] && grep -q 'cluster-lasuite-21.3.474 is needed by the list' '$W/tomb1'" "stable-keep reads the argocd_pins of the tombstone file: a pin that stable does not hold stops the list, naming it (rc=$rcT)"
rm -f "$PINS/charts/cluster-argocd/values-aoa-lasuite.yaml"
# the floor: a root with fewer distinct pins than SUITE_ROOT_PINS (4) stops the list, whatever its duplicates (3 distinct, 6 lines)
P3="$W/pin3"; mkdir -p "$P3/charts"; suite_root "$P3" a:21.3.1 base:21.3.5 base:21.3.6 a:21.3.1 base:21.3.5 base:21.3.6
keep_p3() { python3 -I "$KEEP" "$M" --major 21 --recent 2 --majors "19" --pins "$P3"; }
keep_p3 > /dev/null 2> "$W/pin3.err"; rc3p=$?
check "[[ $rc3p -eq 2 ]] && grep -q 'gives 3 distinct pins, at least 4' '$W/pin3.err'" "a root with 3 distinct pins (6 lines, duplicates included) stops the list: the floor is 4 distinct pins (rc=$rc3p)"
printf 'x:\n  chart: a\n  targetRevision: "21.3.2"\n' > "$PINS/charts/demo/examples/argocd/exact.yaml"
check "keep | grepq -qx 'a-21.3.2'" "an exact targetRevision of an example is a pin too, a range (21.3.x) is not"
rm -f "$PINS/charts/demo/examples/argocd/exact.yaml"
rmdir "$PINS/empty" 2>/dev/null; mkdir -p "$W/nopin"
python3 -I "$KEEP" "$M" --major 21 --recent 2 --pins "$W/nopin" > /dev/null 2>&1; rcp=$?
check "[[ $rcp -eq 2 ]]" "--pins on a tree without values files or examples fails closed (rc=$rcp)"
# a sync-pull brings back every old version (same bytes in the directory of the major): the list does not change
for v in 21.3.1 21.3.2 21.3.3; do cp -p "$M/21/a-$v.tgz" "$M/stable/" 2>/dev/null; done
cp -p "$M/20/a-20.1.8.tgz" "$M/18/a-18.1.1.tgz" "$M/19/a-19.2.0.tgz" "$M/stable/"
check "[[ \"\$(keep | names)\" == '$out' ]]" "a sync-pull that brings the left-out versions back into stable does not change the list"
MARK=other pkg "$M/stable" a 18.1.1
check "keep | grepq -qx 'a-18.1.1'" "a version of stable whose bytes differ from the copy of its major is kept (no other index serves those bytes)"
rm -f "$M/stable/a-18.1.1.tgz"
keep --write "$W/keep.txt" >/dev/null; rc=$?
check "[[ $rc -eq 0 ]] && head -1 '$W/keep.txt' | grepq -q '^# Keep-list' && keep --check '$W/keep.txt' >/dev/null" "--write writes the list after a comment header, --check accepts it"
both 21 a 21.3.6
keep --check "$W/keep.txt" > "$W/c1" 2>&1; rc=$?
check "[[ $rc -eq 1 ]] && grep -q 'enters: a-21.3.6' '$W/c1' && grep -q 'leaves: a-21.3.4' '$W/c1' && grep -q 'make stable-keep' '$W/c1'" "a new release makes the list out of date: --check names what enters and leaves (rc=$rc)"
python3 -I "$KEEP" "$W/none" --major 21 --recent 2 > /dev/null 2>&1; rc1=$?
python3 -I "$KEEP" "$M" --major 21 --recent 2 --majors 'x;y' > /dev/null 2>&1; rc2=$?
mkdir -p "$W/empty/stable"; python3 -I "$KEEP" "$W/empty" --major 21 --recent 2 > /dev/null 2>&1; rc3=$?
check "[[ $rc1 -eq 2 && $rc2 -eq 2 && $rc3 -eq 2 ]]" "a missing mirror, a bad --majors and an empty stable fail closed (rc $rc1 $rc2 $rc3)"

# 2. index-guard with a keep-list
# idx NAME...: an index with one entry per "chart-version", grouped by chart
idx() {
  python3 -I -c 'import sys, yaml
e = {}
for n in sys.argv[1:]:
    c, v = n.rsplit("-", 1)
    e.setdefault(c, []).append({"version": v, "digest": "d-" + n, "urls": ["https://example.invalid/stable/%s.tgz" % n]})
print(yaml.safe_dump({"apiVersion": "v1", "entries": e}))' "$@"
}
idx a-1.0.0 a-1.0.1 b-1.0.0 > "$W/served.yaml"
printf '# list\na-1.0.1\nb-1.0.0\n' > "$W/k1"; idx a-1.0.1 b-1.0.0 > "$W/n1.yaml"
python3 -I "$GUARD" "$W/served.yaml" "$W/n1.yaml" --keep-list "$W/k1" > "$W/g1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '1 version(s) leave the index, as the reviewed keep-list says' '$W/g1'" "a served version left out of the keep-list may leave the index (rc=$rc)"
idx a-1.0.1 b-1.0.0 c-1.0.0 > "$W/n2.yaml"
python3 -I "$GUARD" "$W/served.yaml" "$W/n2.yaml" --keep-list "$W/k1" > "$W/g2" 2>&1; rc=$?
check "[[ $rc -eq 1 ]] && grep -q 'c-1.0.0 is in the new index and not in the keep-list' '$W/g2'" "a version indexed outside the keep-list is refused"
printf 'a-1.0.0\na-1.0.1\nb-1.0.0\n' > "$W/k3"
python3 -I "$GUARD" "$W/served.yaml" "$W/n1.yaml" --keep-list "$W/k3" > "$W/g3" 2>&1; rc=$?
check "[[ $rc -eq 1 ]] && grep -q 'a-1.0.0 is in the keep-list and missing from the new index' '$W/g3'" "a version of the keep-list missing from the new index is refused"
printf 'a-1.0.0\nb-1.0.0\n' > "$W/k4"; idx a-1.0.0 b-1.0.0 > "$W/n4.yaml"
python3 -I "$GUARD" "$W/served.yaml" "$W/n4.yaml" --keep-list "$W/k4" > "$W/g4" 2>&1; rc=$?
check "[[ $rc -eq 1 ]] && grep -q 'a-1.0.1 is the latest served version of its chart and the keep-list drops it' '$W/g4'" "the latest served version of a chart never leaves without a higher one"
printf 'a-2.0.0\nb-1.0.0\n' > "$W/k5"; idx a-2.0.0 b-1.0.0 > "$W/n5.yaml"
python3 -I "$GUARD" "$W/served.yaml" "$W/n5.yaml" --keep-list "$W/k5" > "$W/g5" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "the latest served version may leave when the new index serves a higher one (rc=$rc)"
printf 'apiVersion: v1\nentries:\n  b:\n  - version: 1.0.0\n    digest: changed\n    urls: [https://example.invalid/stable/b-1.0.0.tgz]\n  a:\n  - version: 1.0.1\n    digest: d-a-1.0.1\n    urls: [https://example.invalid/stable/a-1.0.1.tgz]\n' > "$W/n6.yaml"
python3 -I "$GUARD" "$W/served.yaml" "$W/n6.yaml" --keep-list "$W/k1" > "$W/g6" 2>&1; rc=$?
check "[[ $rc -eq 1 ]] && grep -q 'b-1.0.0 has another digest' '$W/g6'" "a kept version keeps its digest: the keep-list does not relax that"
printf '# nothing\n' > "$W/k7"
python3 -I "$GUARD" "$W/served.yaml" "$W/n1.yaml" --keep-list "$W/k7" > /dev/null 2>&1; rc=$?
check "[[ $rc -eq 2 ]]" "an empty keep-list is refused (rc=$rc)"

# 3. publish of the stable index
publish() { run publishWithStage eval 'HELM_REPO_BASEURL=https://example.invalid; publishEnteringCheck stable && doHelmrepositoryRefresh stable stable "$HELM_REPO_BASEURL" Publish 36 no'; }
bcp() { mkdir -p "$(dirname "$B/$1")"; cp -- "$2" "$B/$1"; openssl dgst -sha256 -binary "$B/$1" | base64 -w0 > "$B/$1.sha256"; }
complete_mirror() {  # every package of stable and of the lines has its .prov (the same bytes in stable and in the line) and is on the bucket
  local f key
  for f in "$M"/stable/*.tgz "$M"/21/*.tgz "$M"/20/*.tgz; do
    [[ -f "$f" ]] || continue
    [[ -f "$f.prov" ]] || printf 'prov of %s\n' "$(basename "$f")" > "$f.prov"
    key=${f#"$M/"}
    bcp "$key" "$f"; bcp "$key.prov" "$f.prov"
  done
}
setup() {
  newrepo_s3
  M="$W/repo/.reposync"
  for v in 21.3.0 21.3.1 21.3.2 21.3.3; do both 21 demo "$v"; done
  both 20 demo 20.1.1
  both 21 xtra 21.3.1
  complete_mirror
  mkdir -p "$W/repo/charts/cluster-argocd"; printf 'a:\n  chart: demo\n  rev: 21.3.1\n' > "$W/repo/charts/cluster-argocd/values-x.yaml"
  suite_root "$W/repo" demo:21.3.1 demo:21.3.3 demo:20.1.1 xtra:21.3.1
  mkdir -p "$FAKE_SERVED/stable"
  printf 'apiVersion: v1\nentries: {}\n' > "$FAKE_SERVED/stable/index.yaml"
  echo "docs index before" > "$W/repo/docs/repos/stable/index.yaml"
}
newrepo_s3() { mkrepo; cp "$ROOT/.tools/stable-keep.py" "$W/repo/.tools/"; reset_logs; rm -rf "$FAKE_S3_DIR" "$FAKE_SERVED"; mkdir -p "$FAKE_S3_DIR/sx-helm-repository-prod" "$FAKE_SERVED"; }
commit_list() { (cd "$W/repo" && python3 -I .tools/stable-keep.py .reposync --major 21 --recent 2 --majors "19 18 16 14 12" --pins . --write .tools/stable-keep.txt >/dev/null) && G add .tools/stable-keep.txt docs && G commit -q -m list; }

setup; G add -A; G commit -q -m base2
publish > "$W/p1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'stable-keep.txt is missing, not committed' '$W/p1' && ! grep -q 's3 sync\|put-object' '$W/aws.log' && [[ \"\$(cat $W/repo/docs/repos/stable/index.yaml)\" == 'docs index before' ]]" "no keep-list: the stable publish is refused, nothing uploaded"
setup; commit_list; echo "demo-21.3.1" >> "$W/repo/.tools/stable-keep.txt"
publish > "$W/p2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'changed in the working copy' '$W/p2' && ! grep -q 's3 sync\|put-object' '$W/aws.log'" "a keep-list changed in the working copy is refused"
setup; commit_list; G update-index --assume-unchanged .tools/stable-keep.txt; echo "demo-21.3.1" >> "$W/repo/.tools/stable-keep.txt"
publish > "$W/p2b" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'changed in the working copy' '$W/p2b' && ! grep -q 's3 sync\|put-object' '$W/aws.log'" "a keep-list edited under assume-unchanged (git diff says nothing) is refused too (rc=$rc)"
G update-index --no-assume-unchanged .tools/stable-keep.txt
setup; commit_list; both 21 demo 21.3.4
publish > "$W/p3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'enters: demo-21.3.4' '$W/p3' && grep -q 'leaves: demo-21.3.2' '$W/p3' && ! grep -q 's3 sync\|put-object' '$W/aws.log'" "a keep-list out of date (a new release) is refused, with what enters and leaves"
setup; commit_list
publish > "$W/p4" 2>&1; rc=$?
got=$(python3 -I -c 'import sys, yaml; e = yaml.safe_load(open(sys.argv[1]))["entries"]; print(" ".join(sorted("%s-%s" % (c, v["version"]) for c in e for v in e[c])))' "$W/repo/docs/repos/stable/index.yaml" 2>/dev/null)
check "[[ $rc -eq 0 && '$got' == 'demo-20.1.1 demo-21.3.1 demo-21.3.2 demo-21.3.3 xtra-21.3.1' ]]" "the stable index holds exactly the keep-list: the pinned version (demo-21.3.1) stays, a version outside it (demo-21.3.0) does not (rc=$rc: $got)"
check "grep -q 'url.*https://example.invalid/stable/demo-21.3.3.tgz\|https://example.invalid/stable/demo-21.3.3.tgz' '$W/repo/docs/repos/stable/index.yaml' && ! find '$W/repo/.reposync' -maxdepth 1 -name '.stable-index.*' | grepq -q ." "the urls point at the stable repository and the staging directory is removed"
check "[[ -e '$FAKE_S3_DIR/sx-helm-repository-prod/stable/index.yaml' ]]" "the index goes out"
# the served index has versions the list leaves out: they leave, and the publish says so
setup; commit_list
python3 -I -c 'import sys, yaml; print(yaml.safe_dump({"apiVersion": "v1", "entries": {"demo": [{"version": "21.3.0", "digest": "x", "urls": ["https://example.invalid/stable/demo-21.3.0.tgz"]}]}}))' > "$FAKE_SERVED/stable/index.yaml"
publish > "$W/p5" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q '1 version(s) leave the index, as the reviewed keep-list says' '$W/p5'" "a served version that the list leaves out leaves the index, and the publish says so (rc=$rc)"
# the release-21 index is not filtered
setup; commit_list; mkdir -p "$W/repo/docs/repos/21" "$FAKE_SERVED/21"; printf 'apiVersion: v1\nentries: {}\n' > "$FAKE_SERVED/21/index.yaml"
run publishWithStage eval 'HELM_REPO_BASEURL=https://example.invalid; publishEnteringCheck 21 && doHelmrepositoryRefresh release-21 21 "$HELM_REPO_BASEURL" Publish 36 no' > "$W/p6" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(grep -c 'version: 21.3' '$W/repo/docs/repos/21/index.yaml') -eq 5 ]]" "the release-21 index still serves every version of its mirror: demo 21.3.0 to 21.3.3 and xtra 21.3.1 (rc=$rc)"

# HP1: make stable-keep names a stable-only version (no copy in the mirror of its line) that the committed stable index does not serve yet
setup; pkg "$M/stable" half 21.3.5; commit_list
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.3.2\n    digest: x\n    urls: [https://example.invalid/stable/demo-21.3.2.tgz]\n' > "$W/repo/docs/repos/stable/index.yaml"
G add docs && G commit -q -m "index without half"
run stableKeepWarnHalf > "$W/w1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'WARN half-21.3.5 is stable only' '$W/w1' && ! grep -q 'WARN demo-21.3.2' '$W/w1'" "make stable-keep names a stable-only version that the committed stable index does not serve, and not a version with its pair (rc=$rc)"
printf 'apiVersion: v1\nentries:\n  half:\n  - version: 21.3.5\n    digest: x\n    urls: [https://example.invalid/stable/half-21.3.5.tgz]\n' > "$W/repo/docs/repos/stable/index.yaml"
G add docs && G commit -q -m "index with half"
run stableKeepWarnHalf > "$W/w2" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! grep -q 'WARN' '$W/w2'" "a stable-only version that the committed index serves is not named (rc=$rc)"
cp -p "$M/stable/half-21.3.5.tgz" "$M/21/"
printf 'apiVersion: v1\nentries:\n  demo:\n  - version: 21.3.2\n    digest: x\n    urls: [https://example.invalid/stable/demo-21.3.2.tgz]\n' > "$W/repo/docs/repos/stable/index.yaml"
G add docs && G commit -q -m "index without half, pair in the mirror"
run stableKeepWarnHalf > "$W/w3" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && ! grep -q 'WARN' '$W/w3'" "a version with its copy in the mirror of its line is not named (rc=$rc)"

# HP1 v3 (M24): the stable partner is checked. A stable entering version whose line copies are absent, or differ, is refused by the
# real keep-list (committed; the rule reads these charts, nothing is stubbed) and nothing is uploaded, committed or pushed
setup; pkg "$M/stable" demo 21.3.4; printf 'prov of demo-21.3.4\n' > "$M/stable/demo-21.3.4.tgz.prov"; commit_list
bcp stable/demo-21.3.4.tgz "$M/stable/demo-21.3.4.tgz"; bcp stable/demo-21.3.4.tgz.prov "$M/stable/demo-21.3.4.tgz.prov"
publish > "$W/q1" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'demo-21.3.4 is not a complete identical pair on the bucket (2 of 4' '$W/q1' && ! grep -q 's3 sync\\|put-object' '$W/aws.log' && [[ \"\$(cat $W/repo/docs/repos/stable/index.yaml)\" == 'docs index before' ]]" "a stable entering version whose line copies are absent is refused, nothing uploaded or committed (rc=$rc)"
MARK=other pkg "$M/21" demo 21.3.4; printf 'prov of other line\n' > "$M/21/demo-21.3.4.tgz.prov"; bcp 21/demo-21.3.4.tgz "$M/21/demo-21.3.4.tgz"; bcp 21/demo-21.3.4.tgz.prov "$M/21/demo-21.3.4.tgz.prov"
publish > "$W/q2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'the local copies of demo-21.3.4 in stable and 21 differ' '$W/q2' && ! grep -q 's3 sync\\|put-object' '$W/aws.log' && [[ \"\$(cat $W/repo/docs/repos/stable/index.yaml)\" == 'docs index before' ]]" "a stable entering version whose line copy differs from the stable copy (each matches its own key) is refused, nothing uploaded (rc=$rc)"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
