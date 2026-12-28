#!/usr/bin/env bash
# Tests of the content reference of .tools/release-verify.sh (RV1): the README and values.yaml of a published package are compared with the
# release commit of the chart at that version (the commit whose subject is `[chart/<c>] x -> <version> :`), not with HEAD. A README edited after
# the release passes; a package that differs from its release commit fails; a version with no release commit falls back to HEAD with a note.
# release-status.py release-commit reads those commits as make status does. Throw-away git repository, real helm (package and show chart),
# a fake curl that serves the bucket (tests/release/fake-s3.py), no network. Usage: tests/release/verify-content.sh
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
grepq() { local last=${*: -1}; if [[ -n $last && -f $last ]]; then grep "$@"; else local in; in=$(cat); grep "$@" <<<"$in"; fi; }
command -v helm >/dev/null 2>&1 || { echo "FAIL helm is not installed"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL python3 is not installed"; exit 1; }
export HOME=$W/home; mkdir -p "$HOME" "$W/bin"
export TMPDIR=$W/tmp; mkdir -p "$TMPDIR"

# the fake curl serves $FAKE_SERVED/<url path> (tests/release/fake-s3.py)
printf '#!/usr/bin/env bash\nexec python3 -I "%s/tests/release/fake-s3.py" curl "$@"\n' "$ROOT" > "$W/bin/curl"; chmod +x "$W/bin/curl"

R=$W/repo; mkdir -p "$R/.tools"
cp "$ROOT/.tools/release-verify.sh" "$ROOT/.tools/release-status.py" "$R/.tools/"
git -C "$R" init -q
g() { git -C "$R" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

# chart VERSION README: the demo chart of the working tree
chart() {
    mkdir -p "$R/charts/demo"
    printf 'apiVersion: v2\nname: demo\nversion: %s\nappVersion: "1"\ntype: application\ndescription: test chart\n' "$1" > "$R/charts/demo/Chart.yaml"
    printf '%s\n' "$2" > "$R/charts/demo/README.md"
    printf 'a: 1\n' > "$R/charts/demo/values.yaml"
}
# the history: a release commit of 21.3.2, then a README edited after it (not a release), then a version bump that is not a release
chart 21.3.1 "v1"; g add -A; g commit -q -m "[chart/demo] 21.3.0 -> 21.3.1 : first"
chart 21.3.2 "v2 released"; g add -A; g commit -q -m "[chart/demo] 21.3.1 -> 21.3.2 : second"
RC=$(g rev-parse HEAD)
chart 21.3.2 "v2 edited after the release"; g add -A; g commit -q -m "[docs] edit the README after the release"
chart 21.3.3 "v2 edited after the release"; g add -A; g commit -q -m "[docs] set the version to 21.3.3 without a release"

# the package of a version, built from a commit (its demo chart), and the bucket that serves it
S=$W/served/stable; mkdir -p "$S"
pkg_from() {  # pkg_from COMMIT VERSION [README-OVERRIDE]: packages the demo chart of COMMIT as demo-VERSION.tgz in $S
    local src=$W/src-$2; rm -rf "$src"; mkdir -p "$src"
    git -C "$R" archive "$1" charts/demo | tar -x -C "$src"
    [[ -n ${3:-} ]] && printf '%s\n' "$3" > "$src/charts/demo/README.md"
    helm package "$src/charts/demo" -d "$S" >/dev/null 2>&1 || return 1
    printf 'fake provenance\n' > "$S/demo-$2.tgz.prov"
}
pkg_from "$RC" 21.3.2
pkg_from "$(g rev-parse HEAD)" 21.3.3
write_index() {  # the stable index of the served packages (the digest of each .tgz)
    python3 -I - "$S" > "$W/served/stable/index.yaml" <<'PY'
import hashlib, os, sys, yaml
d = sys.argv[1]
entries = {}
for f in sorted(os.listdir(d)):
    if f.startswith('demo-') and f.endswith('.tgz'):
        v = f[len('demo-'):-len('.tgz')]
        digest = hashlib.sha256(open(os.path.join(d, f), 'rb').read()).hexdigest()
        entries.setdefault('demo', []).append({'version': v, 'digest': digest, 'urls': ['stable/' + f]})
print(yaml.safe_dump({'apiVersion': 'v1', 'entries': entries}))
PY
}
write_index

verify() {  # verify VERSION: release-verify.sh of the test repository, stable only, one job, its output in $W/verify-VERSION.log
    (cd "$R" && PATH="$W/bin:$PATH" BASE=https://example.invalid REPOS=stable JOBS=1 FAKE_SERVED="$W/served" \
        bash .tools/release-verify.sh "$1" demo) > "$W/verify-$1.log" 2>&1
}

# 1. the release commit of a version
check "[[ \"\$(python3 -I '$R/.tools/release-status.py' '$R' release-commit demo 21.3.2)\" == '$RC' ]]" "release-status.py release-commit gives the release commit of demo 21.3.2"
check "[[ -z \"\$(python3 -I '$R/.tools/release-status.py' '$R' release-commit demo 21.9.9)\" ]]" "release-status.py release-commit gives nothing for a version that no release commit set"

# 2. a README edited after the release passes: the content is compared with the release commit, not with HEAD
verify 21.3.2; rc2=$?
check "[[ $rc2 -eq 0 ]] && grepq -q 'ok   stable/demo content README.md' '$W/verify-21.3.2.log'" "a README changed after the release passes (rc=$rc2)"
check "grepq -q 'compared with git $RC' '$W/verify-21.3.2.log'" "the note names the release commit as the content reference"

# 3. a package that differs from its release commit fails (the digest of the index is the one of this package: only the content check can tell)
rm -f "$S"/demo-21.3.2.tgz; pkg_from "$RC" 21.3.2 "v2 tampered in the package"; write_index
verify 21.3.2; rc3=$?
check "[[ $rc3 -ne 0 ]] && grepq -q 'FAIL stable/demo content README.md differs from git $RC' '$W/verify-21.3.2.log'" "a package whose README differs from its release commit fails (rc=$rc3)"
check "grepq -q 'ok   stable/demo digest' '$W/verify-21.3.2.log'" "the digest of that package matches the index: the failure is the content, not the digest"

# 4. a version with no release commit (and no tag) falls back to HEAD, with a note
rm -f "$S"/demo-21.3.2.tgz; pkg_from "$RC" 21.3.2; write_index
HEADSHA=$(g rev-parse HEAD)
verify 21.3.3; rc4=$?
check "[[ $rc4 -eq 0 ]] && grepq -q 'ok   stable/demo content README.md' '$W/verify-21.3.3.log'" "a version with no release commit is compared with HEAD and passes (rc=$rc4)"
check "grepq -q 'HEAD (no release commit of demo at 21.3.3' '$W/verify-21.3.3.log'" "the fallback to HEAD is noted"

# 5 (sec). tag fallback: a version with no release commit and a tag
g tag 21.3.3 HEAD
verify 21.3.3; rc5=$?
check "[[ $rc5 -eq 0 ]] && grepq -q 'tag 21.3.3 (no release commit of demo at 21.3.3)' '$W/verify-21.3.3.log'" "tag fallback noted (rc=$rc5)"
# 6 (sec). ambiguity: a forged second release commit of 21.3.2 -> content reference unreadable, FAIL
chart 21.3.2 "v2 released"; g add -A; g commit -q -m "[chart/demo] 21.3.1 -> 21.3.2 : forged"
python3 -I "$R/.tools/release-status.py" "$R" release-commit demo 21.3.2 >/dev/null 2>&1; rcv=$?
check "[[ $rcv -eq 2 ]]" "release-commit exits 2 on two release commits (rc=$rcv)"
verify 21.3.2; rc6=$?
check "[[ $rc6 -ne 0 ]] && grepq -q 'content reference cannot be read' '$W/verify-21.3.2.log'" "ambiguous release commit fails the content check (rc=$rc6)"
check "! grepq -q 'ok   stable/demo content' '$W/verify-21.3.2.log'" "no content ok line when ambiguous"
echo "verify-content: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
