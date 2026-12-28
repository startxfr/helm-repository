#!/usr/bin/env bash
# Tests (real git and python3, no network) of .tools/vendor-verify.py (DL1b): the vendored dependencies of a chart, in charts/, against the
# COMMITTED index of their repository (docs/repos/<repo>/index.yaml at HEAD). The index of the working tree never counts. Every case builds
# a small repository and a chart with real .tgz packages (deterministic bytes). Usage: tests/release/dependency-verify.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
# the bucket URL of the release tooling (.tools/config): an internal dependency is BASE/<repo>
source "$ROOT/.tools/config"
BASE=$HELM_REPO_BASEURL
VERIFY="$ROOT/.tools/vendor-verify.py"

# mkpkg OUT DIRNAME YAMLNAME YAMLVERSION [NOTE]: a deterministic .tgz whose top directory is DIRNAME and whose Chart.yaml names YAMLNAME YAMLVERSION;
# NOTE, when given, is the content of one more file of the package (the bytes change, the name and the version do not)
mkpkg() {
    local out=$1 dir=$2 yname=$3 yver=$4 note=${5:-} src
    src=$(mktemp -d "$W/src.XXXXXX")
    mkdir -p "$src/$dir"
    printf 'apiVersion: v2\nname: %s\nversion: %s\n' "$yname" "$yver" > "$src/$dir/Chart.yaml"
    if [[ -n "$note" ]]; then printf '%s\n' "$note" > "$src/$dir/NOTES.txt"; fi
    tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner -cf - -C "$src" "$dir" | gzip -n > "$out"
}
sha_of() { sha256sum "$1" | cut -d' ' -f1; }
mkpkg "$W/good.tgz" dep dep 1.0.0
GOOD=$(sha_of "$W/good.tgz")
mkpkg "$W/evil.tgz" dep evil 1.0.0
EVIL=$(sha_of "$W/evil.tgz")
mkpkg "$W/tampered.tgz" dep dep 1.0.0 "changed after the release"
TAMPERED=$(sha_of "$W/tampered.tgz")
printf 'not a gzip archive\n' > "$W/garbage.tgz"
GARBAGE=$(sha_of "$W/garbage.tgz")

# index FILE ENTRY...: an index with the given entries (name:version:digest, one per argument; the entries of one name are consecutive)
index() {
    local f=$1 e name version digest prev=""; shift
    {
        printf 'apiVersion: v1\nentries:\n'
        for e in "$@"; do
            IFS=: read -r name version digest <<<"$e"
            if [[ "$name" != "$prev" ]]; then printf '  %s:\n' "$name"; prev=$name; fi
            printf '  - name: %s\n    version: %s\n    digest: %s\n' "$name" "$version" "$digest"
        done
    } > "$f"
}

# repo_with_index FILE: a repository whose docs/repos/21/index.yaml is FILE, committed
repo_with_index() {
    rm -rf "$W/repo"; mkdir -p "$W/repo/docs/repos/21"
    cp "$1" "$W/repo/docs/repos/21/index.yaml"
    git -C "$W/repo" init -q
    git -C "$W/repo" add docs
    git -C "$W/repo" commit -q -m "index"
}

# chart [DEPS-FILE]: the chart directory with the dependency block of DEPS-FILE (default: one internal dep dep 1.0.0 on repo 21)
chart() {
    rm -rf "$W/chart"; mkdir -p "$W/chart/charts"
    if [[ $# -ge 1 ]]; then cp "$1" "$W/chart/Chart.yaml"; else
        printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n' "$BASE" > "$W/chart/Chart.yaml"
    fi
}

# verify [ENV...]: runs the verifier on the repository, the chart and the bucket URL; sets RC and OUT
verify() {
    OUT=$( env "$@" python3 -I "$VERIFY" "$W/repo" "$W/chart" "$BASE" "$UPSTREAM_DEPENDENCY_HOSTS" 2>&1 ); RC=$?
}

index "$W/index-good.yaml" "dep:1.0.0:$GOOD"
index "$W/index-evil.yaml" "dep:1.0.0:$EVIL"

# 1. the vendored package is the one the committed index records: passes, and says so
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 0 ]] && grep -q 'dep-1.0.0.tgz from repository 21: sha256 .* matches the committed index' <<<"$OUT"; then ok "the vendored package matches the committed index: passes"; else bad "good package: rc=$RC $OUT"; fi

# 2. a package whose bytes differ from the recorded digest (same name, same version): refused
repo_with_index "$W/index-good.yaml"; chart; cp "$W/tampered.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'differs from the digest' <<<"$OUT" && grep -q 'nothing may be packaged' <<<"$OUT"; then ok "a package that differs from the committed digest is refused"; else bad "digest mismatch: rc=$RC $OUT"; fi

# 3. a pinned dependency that is not vendored: refused
repo_with_index "$W/index-good.yaml"; chart
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'dep-1.0.0.tgz is a dependency of the chart but is not in charts/' <<<"$OUT"; then ok "a missing vendored dependency is refused"; else bad "missing: rc=$RC $OUT"; fi

# 4. a file in charts/ that the chart does not depend on: refused
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"; cp "$W/good.tgz" "$W/chart/charts/other-2.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'other-2.0.0.tgz is in charts/ but is not a dependency' <<<"$OUT"; then ok "an extra file in charts/ is refused"; else bad "extra: rc=$RC $OUT"; fi

# 5. the package names another chart inside, with the digest the index records for the file: the name check refuses it
index "$W/index-renamed.yaml" "dep:1.0.0:$EVIL"; repo_with_index "$W/index-renamed.yaml"; chart; cp "$W/evil.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'its Chart.yaml does not name dep 1.0.0' <<<"$OUT"; then ok "a package whose Chart.yaml names another chart is refused, even with the recorded digest"; else bad "renamed: rc=$RC $OUT"; fi

# 6. the pinned version is not in the committed index: refused
index "$W/index-old.yaml" "dep:0.9.9:$GOOD"; repo_with_index "$W/index-old.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q '0 entries for dep 1.0.0 in the committed index of 21' <<<"$OUT"; then ok "a pinned version missing from the committed index is refused"; else bad "missing version: rc=$RC $OUT"; fi

# 7. the same version twice in the committed index: refused (one entry is needed)
index "$W/index-twice.yaml" "dep:1.0.0:$GOOD" "dep:1.0.0:$EVIL"; repo_with_index "$W/index-twice.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q '2 entries for dep 1.0.0' <<<"$OUT"; then ok "two entries of one version in the committed index are refused"; else bad "twice: rc=$RC $OUT"; fi

# 8. only the committed index counts: a changed working-tree index with the right digest does not make a wrong package pass
index "$W/index-bad.yaml" "dep:1.0.0:$EVIL"; repo_with_index "$W/index-bad.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
cp "$W/index-good.yaml" "$W/repo/docs/repos/21/index.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'differs from the digest' <<<"$OUT"; then ok "the working-tree index is not read: the committed one decides"; else bad "working tree index: rc=$RC $OUT"; fi
# and the other way round: a committed index that is right, changed in the working tree
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
index "$W/index-bad2.yaml" "dep:1.0.0:$EVIL"; cp "$W/index-bad2.yaml" "$W/repo/docs/repos/21/index.yaml"
verify X=1
if [[ $RC -eq 0 ]]; then ok "a committed index that is right still decides when the working tree changed it"; else bad "committed right, working wrong: rc=$RC $OUT"; fi

# 9. the committed index of the repository is missing or unreadable: refused
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
printf 'entries: [unterminated\n' > "$W/repo/docs/repos/21/index.yaml"; git -C "$W/repo" commit -q -am "broken index"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'cannot be read at HEAD' <<<"$OUT"; then ok "an index that does not parse is refused"; else bad "broken index: rc=$RC $OUT"; fi
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
sed -i 's|repository: .*|repository: '"$BASE"'/22|' "$W/chart/Chart.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'docs/repos/22/index.yaml cannot be read at HEAD' <<<"$OUT"; then ok "a repository with no committed index is refused"; else bad "no repo index: rc=$RC $OUT"; fi

# 10. upstream dependencies (not under the bucket URL) are listed and not checked; their file must still be there
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: https://charts.gitlab.io/litmus\n' > "$W/deps-upstream.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-upstream.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
verify X=1
if [[ $RC -eq 0 ]] && grep -q 'litmus-3.0.0.tgz is an upstream dependency (https://charts.gitlab.io/litmus): not checked' <<<"$OUT"; then ok "an upstream dependency is listed as not checked, and passes with its file"; else bad "upstream: rc=$RC $OUT"; fi
chart "$W/deps-upstream.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'litmus-3.0.0.tgz is a dependency of the chart but is not in charts/' <<<"$OUT"; then ok "an upstream dependency that is not vendored is refused"; else bad "upstream missing: rc=$RC $OUT"; fi

# 11. a symbolic link where the package goes: refused
repo_with_index "$W/index-good.yaml"; chart; ln -s "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'dep-1.0.0.tgz is not a regular file' <<<"$OUT"; then ok "a symbolic link in charts/ is refused"; else bad "symlink file: rc=$RC $OUT"; fi

# 12. charts/ itself a symbolic link: refused
repo_with_index "$W/index-good.yaml"; chart; rm -rf "$W/chart/charts"; mkdir -p "$W/elsewhere"; cp "$W/good.tgz" "$W/elsewhere/dep-1.0.0.tgz"; ln -s "$W/elsewhere" "$W/chart/charts"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'charts/ is a symbolic link' <<<"$OUT"; then ok "a symbolic link as charts/ is refused"; else bad "symlink dir: rc=$RC $OUT"; fi

# 13. a repository under the bucket that is more than one path segment: refused; a range instead of a pin: refused
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21/extra\n' "$BASE" > "$W/deps-nested.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-nested.yaml"; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'is not one repository of it' <<<"$OUT"; then ok "a repository path under the bucket with two segments is refused"; else bad "nested repo: rc=$RC $OUT"; fi
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: "^1.0.0"\n  repository: %s/21\n' "$BASE" > "$W/deps-range.yaml"
chart "$W/deps-range.yaml"; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'is not X.Y.Z' <<<"$OUT"; then ok "a version range on a dependency served here is refused (the pin must be exact)"; else bad "range: rc=$RC $OUT"; fi

# 14. the same name at two versions: helm vendors one file per version; a missing one is refused
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n- name: dep\n  version: 2.0.0\n  repository: %s/21\n' "$BASE" "$BASE" > "$W/deps-twice.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-twice.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'dep-2.0.0.tgz is a dependency of the chart but is not in charts/' <<<"$OUT"; then ok "the same name at two versions needs two files: a missing one is refused"; else bad "same name, two versions: rc=$RC $OUT"; fi

# 15. a package that is not a tar archive, with the digest the index records: refused (the Chart.yaml cannot be read)
index "$W/index-garbage.yaml" "dep:1.0.0:$GARBAGE"; repo_with_index "$W/index-garbage.yaml"; chart; cp "$W/garbage.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'its Chart.yaml does not name dep 1.0.0' <<<"$OUT"; then ok "a file that is not a package is refused"; else bad "garbage: rc=$RC $OUT"; fi

# 16. no dependency and no charts/: passes (nothing to verify)
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\n' > "$W/deps-none.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-none.yaml"; rm -rf "$W/chart/charts"
verify X=1
if [[ $RC -eq 0 ]]; then ok "a chart with no dependency passes"; else bad "no dependency: rc=$RC $OUT"; fi

# 17. GIT_* variables of the caller do not change what is read (GIT_DIR points at nothing here)
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify GIT_DIR="$W/nowhere" GIT_INDEX_FILE="$W/nowhere/index"
if [[ $RC -eq 0 ]]; then ok "a GIT_DIR of the caller is ignored: the repository of the root decides"; else bad "GIT_DIR: rc=$RC $OUT"; fi

# big_index FILE DIGEST: an index of more than one megabyte whose entry for dep 1.0.0 is LAST (a truncated read would miss it)
big_index() {
    python3 -I - "$1" "$2" <<'PY'
import sys
out, digest = sys.argv[1], sys.argv[2]
with open(out, 'w') as f:
    f.write('apiVersion: v1\nentries:\n')
    for i in range(12000):
        f.write('  padding-%d:\n  - name: padding-%d\n    version: 1.0.%d\n    digest: %064x\n    description: filler entry, padding the index past one megabyte\n'
                % (i, i, i % 10, i))
    f.write('  dep:\n  - name: dep\n    version: 1.0.0\n    digest: %s\n' % digest)
PY
}

# 18. the aliases of one declaration (the cluster-quay shape: one dependency under two aliases, same name, version and repository): one file, which passes
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: "1.0.0"\n  repository: %s/21\n  alias: dep\n  condition: dep.enabled\n- name: dep\n  version: "1.0.0"\n  repository: %s/21\n  alias: depsec\n  condition: depsec.enabled\n' "$BASE" "$BASE" > "$W/deps-alias.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-alias.yaml"; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 0 ]] && [[ $(grep -c 'dep-1.0.0.tgz from repository 21' <<<"$OUT") -eq 1 ]]; then ok "two aliases of one declaration share one vendored file, which passes"; else bad "aliases: rc=$RC $OUT"; fi

# 19. the same name and version from two repositories: refused (one file cannot be checked against two indexes)
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n- name: dep\n  version: 1.0.0\n  repository: https://charts.example.invalid/dep\n' "$BASE" > "$W/deps-two-repos.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-two-repos.yaml"; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'dep-1.0.0.tgz is declared from two repositories' <<<"$OUT"; then ok "the same name and version from two repositories is refused"; else bad "two repositories: rc=$RC $OUT"; fi

# 20. the same name at two versions, each vendored, each digest checked against its own entry: passes
mkpkg "$W/dep2.tgz" dep dep 2.0.0; DEP2=$(sha_of "$W/dep2.tgz")
index "$W/index-two.yaml" "dep:1.0.0:$GOOD" "dep:2.0.0:$DEP2"
repo_with_index "$W/index-two.yaml"; chart "$W/deps-twice.yaml"; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"; cp "$W/dep2.tgz" "$W/chart/charts/dep-2.0.0.tgz"
verify X=1
if [[ $RC -eq 0 ]] && grep -q 'dep-2.0.0.tgz from repository 21: sha256 .* matches' <<<"$OUT"; then ok "the same name at two versions, both vendored and both matching, passes"; else bad "two versions: rc=$RC $OUT"; fi

# 21. an index of more than one megabyte is read whole: its last entry is found and its digest compared
big_index "$W/index-big.yaml" "$GOOD"; big_index "$W/index-big-evil.yaml" "$EVIL"
if [[ $(stat -c %s "$W/index-big.yaml") -gt 1048576 ]]; then
    repo_with_index "$W/index-big.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
    verify X=1
    if [[ $RC -eq 0 ]] && grep -q 'dep-1.0.0.tgz from repository 21: sha256 .* matches the committed index' <<<"$OUT"; then ok "an index above one megabyte is read whole and its entry is compared"; else bad "big index: rc=$RC $OUT"; fi
    repo_with_index "$W/index-big-evil.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
    verify X=1
    if [[ $RC -eq 1 ]] && grep -q 'differs from the digest' <<<"$OUT"; then ok "the same large index with another digest is refused"; else bad "big index, wrong digest: rc=$RC $OUT"; fi
else
    bad "the large index fixture is not above one megabyte"
fi

# 22. a committed index above MAX_INDEX_BYTES is refused, the message names the constant (it is never read in part)
python3 -I -c 'import sys; open(sys.argv[1], "wb").write(b"# padding\n" * ((33 << 20) // 10 + 1))' "$W/index-huge.yaml"
repo_with_index "$W/index-huge.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'above MAX_INDEX_BYTES' <<<"$OUT"; then ok "an index above the cap is refused and the message names the constant"; else bad "huge index: rc=$RC $OUT"; fi

# 23. an alias in the committed index is refused; so is an anchor without an alias
printf 'apiVersion: v1\nentries:\n  dep:\n  - name: dep\n    version: 1.0.0\n    digest: &d %s\n  other:\n  - name: other\n    version: 1.0.0\n    digest: *d\n' "$GOOD" > "$W/index-alias.yaml"
repo_with_index "$W/index-alias.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'cannot be read at HEAD' <<<"$OUT"; then ok "an alias in the committed index is refused"; else bad "alias in index: rc=$RC $OUT"; fi
printf 'apiVersion: v1\nentries:\n  dep:\n  - name: dep\n    version: 1.0.0\n    digest: &d %s\n' "$GOOD" > "$W/index-anchor.yaml"
repo_with_index "$W/index-anchor.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'cannot be read at HEAD' <<<"$OUT"; then ok "an anchor in the committed index is refused"; else bad "anchor in index: rc=$RC $OUT"; fi

# 24. a Chart.yaml above one megabyte is refused: the dependency block after the filler is never lost to a truncated read
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
{ printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\n'; head -c 1100000 /dev/zero | tr '\0' '#' | fold -w 100; printf '\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n' "$BASE"; } > "$W/chart/Chart.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'Chart.yaml is larger than' <<<"$OUT"; then ok "a Chart.yaml above one megabyte is refused, not read in part"; else bad "large Chart.yaml: rc=$RC $OUT"; fi

# 25. an anchor or an alias in the Chart.yaml of the chart is refused
repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\nannotations:\n  a: &x one\n  b: *x\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s/21\n' "$BASE" > "$W/chart/Chart.yaml"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'Chart.yaml cannot be parsed, or has an anchor or an alias' <<<"$OUT"; then ok "an alias in the Chart.yaml of the chart is refused"; else bad "alias in Chart.yaml: rc=$RC $OUT"; fi

# 26. the digest is compared before the package is opened: a file that is not a package, with another digest, is refused as a digest mismatch
index "$W/index-garbage-wrong.yaml" "dep:1.0.0:$GOOD"; repo_with_index "$W/index-garbage-wrong.yaml"; chart; cp "$W/garbage.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'differs from the digest' <<<"$OUT" && ! grep -q 'does not name' <<<"$OUT"; then ok "the digest decides before the package content is opened"; else bad "digest first: rc=$RC $OUT"; fi

# 27. a URL that names the bucket without being exactly one of its repositories is refused, with a tampered package, in every form: path style,
#     http, an upper-case host (the exact URL is refused as well, in test 2 and in the check of the form below)
for form in pathstyle http upper; do
    case $form in
    pathstyle) url='https://s3.eu-west-3.amazonaws.com/sx-helm-repository-prod/21' ;;
    http) url='http://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/21' ;;
    upper) url=$(tr 'a-z' 'A-Z' <<<"$BASE/21") ;;
    esac
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s\n' "$url" > "$W/deps-$form.yaml"
    repo_with_index "$W/index-good.yaml"; chart "$W/deps-$form.yaml"; cp "$W/tampered.tgz" "$W/chart/charts/dep-1.0.0.tgz"
    verify X=1
    if [[ $RC -eq 1 ]] && grep -q 'names the bucket' <<<"$OUT"; then ok "a $form URL of the bucket with a tampered package is refused"; else bad "$form URL: rc=$RC $OUT"; fi
done

# 28. an http upstream repository is refused (only https and oci can be upstream)
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: http://charts.example.invalid/litmus\n' > "$W/deps-http-up.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-http-up.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'has the scheme http' <<<"$OUT"; then ok "an http upstream repository is refused"; else bad "http upstream: rc=$RC $OUT"; fi

# 29. an oci upstream repository is listed and not checked, and passes with its file
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: oci://ghcr.io/charts\n' > "$W/deps-oci.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-oci.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
verify X=1
if [[ $RC -eq 0 ]] && grep -q 'litmus-3.0.0.tgz is an upstream dependency (oci://ghcr.io/charts): not checked' <<<"$OUT"; then ok "an oci upstream repository is listed as not checked, and passes with its file"; else bad "oci upstream: rc=$RC $OUT"; fi

# 30. credentials in a URL are never printed: an upstream https URL with credentials passes and is shown masked
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: https://user:secret-value@charts.gitlab.io/\n' > "$W/deps-cred-up.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-cred-up.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'URL with credentials, not shown' <<<"$OUT" && ! grep -q 'secret-value' <<<"$OUT"; then ok "an upstream URL with credentials is refused, and its credentials are not printed"; else bad "credentials upstream: rc=$RC $OUT"; fi

# 31. a URL with credentials that names the bucket is refused, and its credentials are not printed
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: https://user:secret-value@s3.eu-west-3.amazonaws.com/sx-helm-repository-prod/21\n' > "$W/deps-cred-bucket.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-cred-bucket.yaml"; cp "$W/tampered.tgz" "$W/chart/charts/dep-1.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'names the bucket' <<<"$OUT" && ! grep -q 'secret-value' <<<"$OUT"; then ok "a bucket URL with credentials is refused, and its credentials are not printed"; else bad "credentials bucket: rc=$RC $OUT"; fi

# 32. a percent-encoded spelling of the bucket is the bucket: refused with a tampered package, whatever the encoding (single, double, host)
for url in 'https://s3.eu-west-3.amazonaws.com/sx%2Dhelm-repository-prod/21' 'https://s3.eu-west-3.amazonaws.com/sx-helm-repository-pro%64/21' \
           'https://sx%2Dhelm-repository-prod.s3.eu-west-3.amazonaws.com/21' 'https://s3.eu-west-3.amazonaws.com/sx%252Dhelm-repository-prod/21'; do
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: dep\n  version: 1.0.0\n  repository: %s\n' "$url" > "$W/deps-enc.yaml"
    repo_with_index "$W/index-good.yaml"; chart "$W/deps-enc.yaml"; cp "$W/tampered.tgz" "$W/chart/charts/dep-1.0.0.tgz"
    verify X=1
    if [[ $RC -eq 1 ]] && grep -q 'percent escape' <<<"$OUT"; then ok "an encoded bucket URL ($url) with a tampered package is refused"; else bad "encoded bucket URL $url: rc=$RC $OUT"; fi
done

# 33. a percent escape in an upstream URL is refused, even on a listed host: an escape can hide a bucket name
printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: https://charts.gitlab.io/a%%20b\n' > "$W/deps-pct-up.yaml"
repo_with_index "$W/index-good.yaml"; chart "$W/deps-pct-up.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
verify X=1
if [[ $RC -eq 1 ]] && grep -q 'percent escape' <<<"$OUT"; then ok "a percent escape in an upstream URL is refused, on a listed host"; else bad "percent upstream: rc=$RC $OUT"; fi

# 34. HELM_REPO_BASEURL must be https://<host> with no path, query or credentials: any other base is refused before any URL is read
base_ok=yes
for bad in '' 'https://' 'https://.s3..amazonaws.com' 'http://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com' 'https://u@sx-helm-repository-prod.s3.eu-west-3.amazonaws.com' \
           'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/21' 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com?x=1'; do
    repo_with_index "$W/index-good.yaml"; chart; cp "$W/good.tgz" "$W/chart/charts/dep-1.0.0.tgz"
    OUT=$( python3 -I "$VERIFY" "$W/repo" "$W/chart" "$bad" "$UPSTREAM_DEPENDENCY_HOSTS" 2>&1 ); RC=$?
    if [[ $RC -ne 1 ]] || ! grep -q 'HELM_REPO_BASEURL must be' <<<"$OUT"; then base_ok=no; echo "     base accepted: '$bad' rc=$RC"; fi
done
[[ $base_ok == yes ]] && ok "a base URL that is not https://<host> (empty, no host, dotted empty label, http, credentials, path, query) is refused" || bad "base URL check"

# 35. each host of UPSTREAM_DEPENDENCY_HOSTS is accepted as an upstream repository (https, and oci for ghcr.io), listed and not checked
hosts_ok=yes
for h in $UPSTREAM_DEPENDENCY_HOSTS; do
    case $h in ghcr.io) u="oci://$h/charts" ;; *) u="https://$h/charts" ;; esac
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: %s\n' "$u" > "$W/deps-host.yaml"
    repo_with_index "$W/index-good.yaml"; chart "$W/deps-host.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
    verify X=1
    if [[ $RC -ne 0 ]] || ! grep -qF "is an upstream dependency ($u): not checked" <<<"$OUT"; then hosts_ok=no; echo "     refused: $u rc=$RC"; fi
done
[[ $hosts_ok == yes ]] && ok "each host of UPSTREAM_DEPENDENCY_HOSTS is accepted as upstream (https, and oci for ghcr.io)" || bad "a listed host is refused"

# 36. a host that is not in the list is refused, an unknown https host included; a host that only shares a suffix with a listed one too
for u in 'https://evil.example/x' 'https://charts.gitlab.io.evil.example/x' 'https://gitlab.io/x'; do
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: %s\n' "$u" > "$W/deps-unknown.yaml"
    repo_with_index "$W/index-good.yaml"; chart "$W/deps-unknown.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
    verify X=1
    if [[ $RC -eq 1 ]] && grep -q 'is not a host of UPSTREAM_DEPENDENCY_HOSTS' <<<"$OUT"; then ok "a host outside the list is refused ($u)"; else bad "unknown host $u: rc=$RC $OUT"; fi
done

# 37. on a listed host, a port, a query or a fragment is refused (an upstream repository is the bare host and a path)
for u in 'https://charts.gitlab.io:8443/x' 'https://charts.gitlab.io/x?y=1' 'https://charts.gitlab.io/x#frag'; do
    printf 'apiVersion: v2\nname: demo\nversion: 21.3.1\ndependencies:\n- name: litmus\n  version: 3.0.0\n  repository: %s\n' "$u" > "$W/deps-port.yaml"
    repo_with_index "$W/index-good.yaml"; chart "$W/deps-port.yaml"; printf 'anything' > "$W/chart/charts/litmus-3.0.0.tgz"
    verify X=1
    if [[ $RC -eq 1 ]] && grep -q 'credentials, a port, a query or a fragment' <<<"$OUT"; then ok "a listed host with a port, query or fragment is refused ($u)"; else bad "port/query/fragment $u: rc=$RC $OUT"; fi
done

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
