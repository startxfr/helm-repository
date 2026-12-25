#!/usr/bin/env bash
# Read-only verification of a published release (nothing is written to S3).
# Usage: .tools/release-verify.sh <version> [chart ...]      e.g. .tools/release-verify.sh 21.3.389
# For every chart of the repository, on the stable and 21 repositories of the HTTPS endpoint:
#   http      <chart>-<version>.tgz and .tgz.prov answer HTTP 200
#   version   `helm show chart` version == <version>
#   deps-https every dependencies[].repository starts with https:// (oci:// accepted: upstream registry)
#   pins      every internal dependency (served by this bucket and a chart of this repository) is pinned on a version strictly lower than <version> (ADR-0006) that this bucket serves;
#             releases before PINS_RULE_FROM (default 21.3.412) predate the rule: a pin equal to the release is accepted, the pin must only be served
#   digest    sha256 of the .tgz == digest of the entry in the repository index.yaml
#   content   README.md and values.yaml of the package == the files of the git commit that is the content reference of the chart: its release
#             commit at <version> (the commit whose subject is `[chart/<c>] x → <version> :`, found as `make status` reads the history), else the
#             tag named <version>, else HEAD. Commits made after the release do not change the files that were packaged, so a README edited
#             after the release does not fail. A chart whose .helmignore excludes *.md ships no README: reported as FAIL, cluster-keepalived.
# Environment: BASE (default https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com), JOBS (default 8),
#              REPOS (default "stable 21"), KEEP=1 keeps the download directory, CONTENT_REF (one git ref for every chart, overrides the default).
# Run it from inside the repository (or set ROOT). Exit code: 0 when every check passes, 1 otherwise. Needs curl, helm, tar, sha256sum, python3 (PyYAML), git.
set -uo pipefail
VERSION=${1:?usage: release-verify.sh <version> [chart ...]}; shift || true
ROOT=${ROOT:-$(git rev-parse --show-toplevel)}; cd "$ROOT" || exit 2
BASE=${BASE:-https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com}
JOBS=${JOBS:-8}; REPOS=${REPOS:-"stable 21"}
W=$(mktemp -d); [[ ${KEEP:-0} == 1 ]] || trap 'rm -rf "$W"' EXIT
PINS_RULE_FROM=${PINS_RULE_FROM:-21.3.412}   # first release that follows ADR-0006 (pin strictly lower than the release)
if [[ -n ${CONTENT_REF:-} ]]; then
    git rev-parse -q --verify "$CONTENT_REF^{commit}" >/dev/null || { echo "FAIL CONTENT_REF $CONTENT_REF is not a git commit, tag or branch"; exit 2; }
    echo "note  content of every chart is compared with git $CONTENT_REF (CONTENT_REF)"
else
    echo "note  content of each chart is compared with its release commit at $VERSION (fallback: the tag $VERSION, then HEAD)"
fi
# the content reference of one chart (see the header): prints "<ref><TAB><note>", exit 1 when the release commit cannot be read
chart_ref() {
    local c=$1 sha
    if [[ -n ${CONTENT_REF:-} ]]; then printf '%s\t%s\n' "$CONTENT_REF" "CONTENT_REF"; return 0; fi
    sha=$(python3 -I "$ROOT/.tools/release-status.py" "$ROOT" release-commit "$c" "$VERSION") || return 1
    if [[ -n $sha ]]; then printf '%s\t%s\n' "$sha" "release commit of $c at $VERSION"; return 0; fi
    if git rev-parse -q --verify "refs/tags/$VERSION^{commit}" >/dev/null; then printf '%s\t%s\n' "$VERSION" "tag $VERSION (no release commit of $c at $VERSION)"; return 0; fi
    printf '%s\t%s\n' HEAD "HEAD (no release commit of $c at $VERSION and no tag $VERSION)"
}
export BASE VERSION W ROOT REPOS PINS_RULE_FROM CONTENT_REF
if [[ $VERSION != "$PINS_RULE_FROM" && $(printf '%s\n%s\n' "$VERSION" "$PINS_RULE_FROM" | sort -V | head -1) == "$VERSION" ]]; then
    echo "note  release $VERSION predates ADR-0006 (rule from $PINS_RULE_FROM): the pins are only checked as served, a pin equal to the release is accepted"
fi

CHARTS=("$@")
if [[ ${#CHARTS[@]} -eq 0 ]]; then
    # a retired chart (RETIRED_CHARTS in .tools/config) is not part of a new release: it is not expected on the indexes
    RETIRED=$(bash -c 'source .tools/config >/dev/null 2>&1; echo "${RETIRED_CHARTS:-}"')
    read -r -a RETIRED_LIST <<< "$RETIRED"
    for d in charts/*/; do
        [[ -f $d/Chart.yaml ]] || continue
        c=$(basename "$d")
        [[ " ${RETIRED_LIST[*]} " == *" $c "* ]] && { echo "note  $c is retired (RETIRED_CHARTS): not checked"; continue; }
        CHARTS+=("$c")
    done
fi
# names of the internal charts (a dependency on one of them must be pinned on the release version)
for d in charts/*/; do [[ -f $d/Chart.yaml ]] && basename "$d"; done > "$W/internal.txt"

for r in $REPOS; do
    curl -fsS --retry 3 "$BASE/$r/index.yaml" -o "$W/index-$r.yaml" || { echo "FAIL index $r: cannot download $BASE/$r/index.yaml"; exit 1; }
done

# digests of the requested version, parsed once (the indexes are large): "<repo> <chart> <digest>"
for r in $REPOS; do
    python3 -I - "$W/index-$r.yaml" "$VERSION" "$r" >> "$W/digests.txt" <<'PY'
import sys
try:
    from yaml import CSafeLoader as L
except ImportError:
    from yaml import SafeLoader as L
import yaml
idx = yaml.load(open(sys.argv[1]), Loader=L)
for name, entries in idx['entries'].items():
    for e in entries:
        if str(e['version']) == sys.argv[2]:
            print(sys.argv[3], name, e['digest'])
PY
done

check_chart() {
    local c=$1 r f code rc=0
    for r in $REPOS; do
        local tgz="$c-$VERSION.tgz" dir="$W/$r/$c"; mkdir -p "$dir"
        for f in "$tgz" "$tgz.prov"; do
            code=$(curl -s -o "$dir/$f" -w '%{http_code}' --retry 3 "$BASE/$r/$f")
            if [[ $code == 200 ]]; then echo "ok   $r/$c http $f"; else echo "FAIL $r/$c http $f: HTTP $code"; rc=1; fi
        done
        [[ -s $dir/$tgz ]] || continue
        local v; v=$(helm show chart "$dir/$tgz" 2>/dev/null | awk '/^version:/{gsub(/"/,"",$2); print $2; exit}')
        if [[ $v == "$VERSION" ]]; then echo "ok   $r/$c version $v"; else echo "FAIL $r/$c version: package says '$v'"; rc=1; fi
        # dependencies: https and internal pins
        python3 -I - "$dir/$tgz" "$W/internal.txt" "$VERSION" "$r/$c" "$BASE" "$PINS_RULE_FROM" <<'PY' || rc=1
import re, sys, tarfile, urllib.request, yaml

def vt(v):
    m = re.fullmatch(r'(\d+)\.(\d+)\.(\d+)', str(v or ''))
    return tuple(map(int, m.groups())) if m else None

tgz, internal, ver, tag, base, rule_from = sys.argv[1:7]
legacy = vt(ver) is not None and vt(rule_from) is not None and vt(ver) < vt(rule_from)  # before ADR-0006
names = set(open(internal).read().split())
with tarfile.open(tgz) as t:
    m = next(x for x in t.getmembers() if x.name.count('/') == 1 and x.name.endswith('/Chart.yaml'))
    y = yaml.safe_load(t.extractfile(m))
bad = 0
for d in y.get('dependencies') or []:
    repo = str(d.get('repository', ''))
    if repo and not repo.startswith(('https://', 'oci://')):  # oci:// = upstream registry (cluster-kargo)
        print(f"FAIL {tag} deps-https {d['name']}: {repo}"); bad = 1
    # internal = served by this repository (a name alone is not enough: the upstream chaos-mesh chart exists too)
    # ADR-0006: the pin is a version already published, strictly lower than the release (never the release itself)
    if repo.startswith(base) and d['name'] in names:
        pin, rel = vt(d.get('version')), vt(ver)
        if legacy and str(d.get('version')) == ver:
            continue  # releases up to 21.3.410 pinned the release itself: served by construction
        if not legacy and (pin is None or rel is None or pin >= rel):
            print(f"FAIL {tag} pins {d['name']}: {d.get('version')} is not an exact version lower than {ver}"); bad = 1
            continue
        url = f"{repo.rstrip('/')}/{d['name']}-{d.get('version')}.tgz"
        try:
            ok = urllib.request.urlopen(urllib.request.Request(url, method='HEAD'), timeout=30).status == 200
        except Exception:
            ok = False
        if not ok:
            print(f"FAIL {tag} pins {d['name']}: {d.get('version')} is not served ({url})"); bad = 1
if not bad: print(f"ok   {tag} deps-https/pins ({len(y.get('dependencies') or [])} dependencies)")
sys.exit(bad)
PY
        # digest of the index
        local want have
        want=$(awk -v r="$r" -v c="$c" '$1==r && $2==c {print $3}' "$W/digests.txt")
        have=$(sha256sum "$dir/$tgz" | cut -d' ' -f1)
        if [[ -z $want ]]; then echo "FAIL $r/$c digest no $VERSION entry in the index"; rc=1
        elif [[ $want == "$have" ]]; then echo "ok   $r/$c digest"; else echo "FAIL $r/$c digest index $want != file $have"; rc=1; fi
        # content against the content reference of this chart (chart_ref): its release commit at VERSION, else the tag, else HEAD
        local refline ref="" note
        if refline=$(chart_ref "$c"); then ref=${refline%%$'\t'*}; note=${refline#*$'\t'}; echo "note  $r/$c content is compared with git $ref: $note"
        else echo "FAIL $r/$c content: the content reference cannot be read (see above)"; rc=1; fi
        mkdir -p "$dir/x"; tar -xzf "$dir/$tgz" -C "$dir/x"
        for f in README.md values.yaml; do
            if [[ -n $ref ]] && git show "$ref:charts/$c/$f" 2>/dev/null | cmp -s - "$dir/x/$c/$f"; then echo "ok   $r/$c content $f"
            else echo "FAIL $r/$c content $f differs from git ${ref:-unknown}"; rc=1; fi
        done
    done
    return $rc
}
export -f chart_ref
export -f check_chart
printf '%s\n' "${CHARTS[@]}" | xargs -P "$JOBS" -I{} bash -c 'check_chart {} > "$W/out-{}.log" 2>&1; echo $? > "$W/rc-{}"'
cat "$W"/out-*.log
fail=0
for c in "${CHARTS[@]}"; do [[ $(cat "$W/rc-$c" 2>/dev/null || echo 1) == 0 ]] || fail=$((fail+1)); done
echo "--- per check (ok / FAIL)"
for k in http version deps-https pins digest content; do
    printf '%-10s %s ok / %s FAIL\n' "$k" "$(cat "$W"/out-*.log | awk -v k="$k" '$1=="ok" && ($3==k || $3 ~ "^"k"$" || ($3=="deps-https/pins" && (k=="deps-https" || k=="pins"))) {n++} END{print n+0}')" \
        "$(cat "$W"/out-*.log | awk -v k="$k" '$1=="FAIL" && $3==k {n++} END{print n+0}')"
done
echo "release $VERSION: ${#CHARTS[@]} chart(s) checked, $fail with failures"
[[ $fail -eq 0 ]]
