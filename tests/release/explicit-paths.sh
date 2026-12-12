#!/usr/bin/env bash
# Tests (real git in a throw-away repository, fake aws, helm and gpg, no network) of the explicit paths and of the guard of a release
# (ADR-0010, WP-0004 phase 0): a release commits and packages only reviewed files, it never switches branches, and it stops when git
# lists something it does not own.
# The test is isolated from the workstation: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files set to /dev/null, and fake
# aws, helm, gpg and git first on PATH. The fake git refuses and logs every push. At the end the call logs are checked: nothing was
# pushed, the fake aws only saw what the release uploads (and nothing at all when a release is stopped), the fake gpg was never called.
# Usage: tests/release/explicit-paths.sh
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
REALGIT=$(command -v git) || { echo "FAIL git is not installed"; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "FAIL yq is not installed"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL python3 is not installed"; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }

for v in $(compgen -e | grep '^AWS_' || true); do unset "$v"; done
export HOME=$W/home GNUPGHOME=$W/gnupg AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true
mkdir -p "$HOME" "$GNUPGHOME" "$W/bin"
: > "$W/aws.log"; : > "$W/helm.log"; : > "$W/gpg.log"; : > "$W/push.log"
cat > "$W/bin/aws" <<S
#!/usr/bin/env bash
echo "aws \$*" >> "$W/aws.log"
exit 0
S
cat > "$W/bin/gpg" <<S
#!/usr/bin/env bash
echo "gpg \$*" >> "$W/gpg.log"
exit 1
S
cat > "$W/bin/helm" <<S
#!/usr/bin/env bash
echo "helm \$*" >> "$W/helm.log"
if [[ "\$1 \$2" == "repo index" ]]; then echo "apiVersion: v1" > "\${@: -1}/index.yaml"; fi
if [[ "\$1" == "package" ]]; then
  name=\$2; version=\$(sed -n 's/^version: *//p' "\$name/Chart.yaml" | tr -d '"')
  tar czf "\$name-\$version.tgz" "\$name"
  [[ "\$*" == *--sign* ]] && echo "fake provenance" > "\$name-\$version.tgz.prov"
fi
exit 0
S
cat > "$W/bin/git" <<S
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == "push" ]] && { echo "git \$*" >> "$W/push.log"; [[ -n "\${FAKE_GIT_PUSH_FAIL:-}" ]] && exit 1; exit 0; }; done
exec "$REALGIT" "\$@"
S
chmod +x "$W/bin/"*
G() { "$REALGIT" -C "$W/repo" "$@"; }

mkrepo() {
  rm -rf "$W/repo"; mkdir -p "$W/repo/.tools" "$W/repo/charts/demo/templates" "$W/repo/charts/other" "$W/repo/docs/charts" "$W/repo/docs/repos/stable" "$W/repo/.reposync/stable" "$W/repo/.reposync/21"
  for f in cli cli-s3 config bump-pins.py history-prune.py; do cp "$ROOT/.tools/$f" "$W/repo/.tools/$f"; done
  echo 21.3.1 > "$W/repo/.tools/repo-release"
  printf 'charts/*/charts\ncharts/*/Chart.lock\n.reposync/*\ncharts/demo/ignored.env\n' > "$W/repo/.gitignore"
  for c in demo other; do
    printf 'apiVersion: v2\nname: %s\ndescription: test\ntype: application\nversion: 21.3.1\nappVersion: "1"\n' "$c" > "$W/repo/charts/$c/Chart.yaml"
    printf '# %s\n\n## History\n\n| Release | Date | Description |\n| ------- | ---- | ----------- |\n| 21.3.1 | 2026-01-01 | Create chart %s |\n' "$c" "$c" > "$W/repo/charts/$c/README.md"
    echo "key: value" > "$W/repo/charts/$c/values.yaml"
    cp "$W/repo/charts/$c/README.md" "$W/repo/docs/charts/$c.md"
  done
  echo "badge latest-v21.3.1" > "$W/repo/README.md"; echo "badge latest-v21.3.1" > "$W/repo/docs/index.md"
  G init -q -b devel && G config user.name test && G config user.email test@example.com && G config commit.gpgsign false && G config tag.gpgsign false
  G add -A && G commit -q -m "base" && G branch master && G branch stable
}
# run <function> [args] inside the fixture, with the real cli sourced
run() (
  cd "$W/repo" || exit 99
  set +u  # the cli is written for a shell without nounset (sx-helm)
  export PROJECT_PATH=$W/repo PROJECT_LIBPATH=$W/repo/.tools PROJECT_CHARTPATH=$W/repo/charts INTERACTIVE=false PATH="$W/bin:$PATH"
  # shellcheck source=/dev/null
  source "$PROJECT_LIBPATH/cli"; source "$PROJECT_LIBPATH/cli-s3"
  "$@"
)
files_of_head() { G show --name-only --format= HEAD | sort | tr '\n' ' '; }
calls() { wc -l < "$1" | tr -d ' '; }
reset_logs() { : > "$W/aws.log"; : > "$W/helm.log"; : > "$W/push.log"; }

# 1. clean release of one chart: only its three files are committed, uploaded and pushed nowhere
mkrepo; reset_logs
run routerChartRelease demo auto 21.3.2 "first" > "$W/out1" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "a clean chart releases (rc=$rc)"
check "[[ \"\$(files_of_head)\" == 'charts/demo/Chart.yaml charts/demo/README.md docs/charts/demo.md ' ]]" "the bump commit holds exactly Chart.yaml, README.md and the docs copy ($(files_of_head))"
check "grep -q '^version: 21.3.2' '$W/repo/charts/demo/Chart.yaml'" "the chart is bumped to 21.3.2"
check "[[ \$(calls '$W/aws.log') -ge 3 ]] && ! grep -v '^aws s3 \(ls\|cp\)' '$W/aws.log' | grep -q ." "the fake aws saw only s3 ls and s3 cp (uploads of the package and its provenance)"
check "grep -q '^helm package demo --sign' '$W/helm.log'" "the package was built by the fake helm, signed by it (no real signing)"

# 2. an untracked file in the chart directory stops the release before anything is bumped
mkrepo; reset_logs; echo x > "$W/repo/charts/demo/stray.txt"
run routerChartRelease demo auto 21.3.2 "stopped" > "$W/out2" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'charts/demo/stray.txt' '$W/out2'" "an untracked file in the chart directory stops the release and is named"
check "[[ \$(G rev-list --count HEAD) -eq 1 ]] && grep -q '^version: 21.3.1' '$W/repo/charts/demo/Chart.yaml'" "nothing is bumped nor committed"
check "[[ \$(calls '$W/aws.log') -eq 0 && \$(calls '$W/helm.log') -eq 0 ]]" "nothing is packaged nor uploaded (aws and helm never called)"

# 3. an ignored file in the chart directory stops it too (helm package ships ignored files), Chart.lock and charts/ do not
mkrepo; reset_logs; echo secret > "$W/repo/charts/demo/ignored.env"
run routerChartRelease demo auto 21.3.2 "stopped" > "$W/out3" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'charts/demo/ignored.env' '$W/out3' && [[ \$(calls '$W/aws.log') -eq 0 ]]" "an ignored file in the chart directory stops the release and nothing is uploaded"
mkrepo; reset_logs; mkdir -p "$W/repo/charts/demo/charts"; echo x > "$W/repo/charts/demo/charts/dep-1.tgz"; echo x > "$W/repo/charts/demo/Chart.lock"
run routerChartRelease demo auto 21.3.2 "ok" > "$W/out3b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]]" "Chart.lock and charts/ (written by helm) are accepted (rc=$rc)"

# 4. an edit of a tracked file of the chart stops it, RELEASE_ALLOW_PATHS lets it through, printed and listed in the commit message
mkrepo; reset_logs; echo "key: changed" > "$W/repo/charts/demo/values.yaml"
run routerChartRelease demo auto 21.3.2 "stopped" > "$W/out4" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'charts/demo/values.yaml' '$W/out4' && [[ \$(G rev-list --count HEAD) -eq 1 ]]" "an uncommitted edit of the chart stops the release, nothing committed"
RELEASE_ALLOW_PATHS="charts/demo/values.yaml" run routerChartRelease demo auto 21.3.2 "with edit" > "$W/out4b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(files_of_head)\" == 'charts/demo/Chart.yaml charts/demo/README.md charts/demo/values.yaml docs/charts/demo.md ' ]]" "RELEASE_ALLOW_PATHS lets the edit through and it is committed with the bump ($(files_of_head))"
check "grep -q 'RELEASE_ALLOW_PATHS accepts these files: charts/demo/values.yaml' '$W/out4b' && G log -1 --format=%B | grep -q 'listed in RELEASE_ALLOW_PATHS: charts/demo/values.yaml'" "the allowed path is printed and named in the commit message"

# 4b. RELEASE_ALLOW_PATHS names files, nothing else: a directory, ".", an absolute or parent path, a glob or a missing file stops the release
mkrepo; reset_logs; echo "work in progress" > "$W/repo/notes-secret.txt"; echo "kind: Stray" > "$W/repo/charts/demo/templates/stray.yaml"
for bad in "." "charts/demo" "charts/demo/" "$W/repo/notes-secret.txt" "../notes.txt" "charts/demo/templates/*" "no-such-file.txt"; do
  RELEASE_ALLOW_PATHS="$bad" run routerChartRelease demo auto 21.3.2 "probe" > "$W/out4c" 2>&1; rc=$?
  check "[[ $rc -ne 0 ]] && grep -q 'RELEASE_ALLOW_PATHS only takes' '$W/out4c' && [[ \$(G rev-list --count HEAD) -eq 1 ]] && [[ \$(calls '$W/aws.log') -eq 0 && \$(calls '$W/helm.log') -eq 0 ]]" "RELEASE_ALLOW_PATHS='$bad' is refused before anything is bumped, committed or packaged"
done
check "! G log --all --name-only --format= | grep -q 'notes-secret.txt\|stray.yaml'" "neither the root file nor the stray template was committed by any probe"
rm -f "$W/repo/charts/demo/templates/stray.yaml"
RELEASE_ALLOW_PATHS="notes-secret.txt" run routerChartRelease demo auto 21.3.2 "named" > "$W/out4d" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && G show --name-only --format= HEAD | grep -qx 'notes-secret.txt' && G log -1 --format=%B | grep -q 'listed in RELEASE_ALLOW_PATHS: notes-secret.txt'" "a file named in RELEASE_ALLOW_PATHS is committed and named in the commit message"
mkrepo; reset_logs; rm "$W/repo/charts/demo/values.yaml"
RELEASE_ALLOW_PATHS="charts/demo/values.yaml" run routerChartRelease demo auto 21.3.2 "deleted on purpose" > "$W/out4e" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && G show --name-status --format= HEAD | grep -q '^D.charts/demo/values.yaml'" "a tracked file deleted on purpose can be named and is committed as a deletion"

# 4c. a failing commit stops the release (a pre-commit hook refuses everything)
mkrepo; reset_logs; printf '#!/bin/sh\necho refused >&2\nexit 1\n' > "$W/repo/.git/hooks/pre-commit"; chmod +x "$W/repo/.git/hooks/pre-commit"
run routerChartRelease demo auto 21.3.2 "hook" > "$W/out4f" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'git commit failed' '$W/out4f' && [[ \$(calls '$W/aws.log') -eq 0 && \$(calls '$W/helm.log') -eq 0 ]]" "a refused commit stops the chart release: nothing packaged, nothing uploaded"
RELEASE_UNSIGNED_TAG=yes RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto > "$W/out4g" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && [[ -z \"\$(G tag -l 21.3.2)\" ]] && [[ \$(calls '$W/push.log') -eq 0 ]]" "a refused commit stops the repository release: no tag, no push"

# 4d. merges: nothing staged may ride on a merge commit, including the one that resolves a generated index conflict
mkrepo; reset_logs
mkdir -p "$W/repo/docs/repos/stable"; echo "generated: base" > "$W/repo/docs/repos/stable/index.yaml"; G add -A; G commit -q -m "index"; G branch -f master; G branch -f stable
echo "generated: devel" > "$W/repo/docs/repos/stable/index.yaml"; G commit -q -am "index devel"
G checkout -q master; echo "generated: master" > "$W/repo/docs/repos/stable/index.yaml"; G commit -q -am "index master"
echo "staged" > "$W/repo/notes.txt"; G add notes.txt
run gitMergeBranch devel > "$W/out4h" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'files are staged' '$W/out4h' && ! G rev-parse -q --verify MERGE_HEAD >/dev/null && ! G log --name-only --format= | grep -q notes.txt" "a merge with a staged file stops before it starts, the file is in no commit"
G reset -q notes.txt; rm -f "$W/repo/notes.txt"
run gitMergeBranch devel > "$W/out4i" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'generated index conflict' '$W/out4i' && [[ \"\$(G diff --name-only HEAD^1 HEAD | tr -d '\\n')\" == 'docs/repos/stable/index.yaml' ]]" "with a clean index the generated index conflict is resolved and the merge commit holds only the index"
G checkout -q devel

# 5. an unrelated modified file elsewhere is not committed and does not stop a chart release
mkrepo; reset_logs; echo "key: changed" > "$W/repo/charts/other/values.yaml"; echo "work in progress" > "$W/repo/notes.txt"
run routerChartRelease demo auto 21.3.2 "isolated" > "$W/out5" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \"\$(files_of_head)\" == 'charts/demo/Chart.yaml charts/demo/README.md docs/charts/demo.md ' ]]" "a modified file of another chart is not committed ($(files_of_head))"
check "G status --porcelain | grep -q 'charts/other/values.yaml' && G status --porcelain | grep -q 'notes.txt'" "the unrelated changes are still pending after the release"

# 6. files staged outside the chart are warned about and not committed
mkrepo; reset_logs; echo "key: staged" > "$W/repo/charts/other/values.yaml"; G add charts/other/values.yaml
run routerChartRelease demo auto 21.3.2 "staged" > "$W/out6" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && grep -q 'WARN.*staged outside' '$W/out6' && [[ \"\$(files_of_head)\" == 'charts/demo/Chart.yaml charts/demo/README.md docs/charts/demo.md ' ]]" "a file staged outside the chart is warned about and not committed"

# 7. a release never switches branches
mkrepo; reset_logs; G checkout -q -b feature
run routerChartRelease demo auto 21.3.2 "wrong branch" > "$W/out7" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'runs on devel' '$W/out7' && [[ \"\$(G branch --show-current)\" == feature ]] && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a chart release from another branch stops and does not checkout"

# 8. a local package neither commits nor guards (sx-helm <chart> package)
mkrepo; reset_logs; echo "key: changed" > "$W/repo/charts/demo/values.yaml"
run routerChartPackage demo > "$W/out8" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(G rev-list --count HEAD) -eq 1 ]] && G status --porcelain | grep -q 'charts/demo/values.yaml'" "a local package commits nothing and leaves the edit pending"

# 9. a chart deletion commits only the chart and its docs copy
mkrepo; reset_logs; echo "work in progress" > "$W/repo/notes.txt"; echo "key: changed" > "$W/repo/charts/other/values.yaml"
FORCE_DELETE= run routerChartDelete demo > "$W/out9" 2>&1; rc=$?
check "[[ \"\$(files_of_head)\" == 'charts/demo/Chart.yaml charts/demo/README.md charts/demo/values.yaml docs/charts/demo.md ' ]] && G status --porcelain | grep -q 'notes.txt' && G status --porcelain | grep -q 'charts/other/values.yaml'" "a deletion commits only the chart and its docs copy ($(files_of_head))"

# 10. the repository release: stray file stops it before any bump, and it commits only its three files
mkrepo; reset_logs; echo "work in progress" > "$W/repo/notes.txt"
RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto > "$W/out10" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'notes.txt' '$W/out10' && [[ \$(G rev-list --count HEAD) -eq 1 ]] && [[ \$(calls '$W/aws.log') -eq 0 ]]" "a repository release stops on a stray file before bumping anything"
mkrepo; reset_logs
RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto > "$W/out10b" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && G log --format=%s devel | grep -q 'update repository content to 21.3.2'" "a clean repository release goes through (rc=$rc)"
check "[[ \"\$(G show --name-only --format= devel | sort | tr '\\n' ' ')\" == '.tools/repo-release README.md docs/index.md ' ]]" "its repository commit holds .tools/repo-release, README.md and docs/index.md"
check "[[ -n \"\$(G tag -l 21.3.2)\" ]] && [[ \"\$(G branch --show-current)\" == devel ]]" "the tag exists and the tree is back on devel"
check "[[ \$(calls '$W/push.log') -ge 2 ]] && ! grep -v 'push \(origin\|gitlab\)' '$W/push.log' | grep -q ." "every push was refused by the fake git and goes to origin or gitlab only"

# 10c. a push that fails stops the release and says so; a legacy branch that cannot be merged stops it before the tag
mkrepo; reset_logs
FAKE_GIT_PUSH_FAIL=yes RELEASE_UNSIGNED_TAG=yes RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto > "$W/out10c" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'git push to origin failed' '$W/out10c' && grep -q 'git push to gitlab failed' '$W/out10c' && grep -q 'NOT fully pushed' '$W/out10c' && [[ -n \"\$(G tag -l 21.3.2)\" ]] && [[ \"\$(G branch --show-current)\" == devel ]]" "a refused push makes the repository release fail (both remotes tried, tag kept locally, back on devel)"
mkrepo; reset_logs; G branch 21.3.1; G checkout -q 21.3.1; echo "legacy line" > "$W/repo/README.md"; G commit -q -am "legacy"; G checkout -q devel
RELEASE_UNSIGNED_TAG=yes RELEASE_ALL=true VERSION=21.3.2 DESC="full" run routerRelease release auto > "$W/out10d" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'cannot merge stable into the branch 21.3.1' '$W/out10d' && [[ -z \"\$(G tag -l 21.3.2)\" ]] && [[ \$(calls '$W/push.log') -eq 0 ]] && ! G rev-parse -q --verify MERGE_HEAD >/dev/null && [[ \"\$(G branch --show-current)\" == devel ]]" "a legacy release branch that does not merge stops the release: no tag, no push, merge aborted, back on devel"
mkrepo; reset_logs; echo "generated: new" > "$W/repo/docs/repos/stable/index.yaml"
FAKE_GIT_PUSH_FAIL=yes run doHelmrepositoryRefresh stable stable "https://example.invalid" Publish 36 no > "$W/out10e" 2>&1; rc=$?
check "[[ $rc -ne 0 ]] && grep -q 'git push to origin failed' '$W/out10e'" "a refused push makes a devel publish fail"
mkrepo; reset_logs
run doHelmrepositoryRefresh stable stable "https://example.invalid" Publish 36 yes > "$W/out10f" 2>&1; rc=$?
check "[[ $rc -eq 0 ]] && [[ \$(calls '$W/push.log') -eq 2 ]] && [[ \"\$(G branch --show-current)\" == devel ]]" "a publish with accepted pushes still succeeds (rc=$rc, back on devel)"

# 11. at the end, the fakes were the only things called
check "[[ ! -s '$W/gpg.log' ]] && [[ -z \"\$(ls -A '$GNUPGHOME')\" ]]" "gpg was never called and the temporary GNUPGHOME is empty (nothing signed for real)"
check "! grep -v '^aws s3 \(ls\|cp\|sync\)' '$W/aws.log' | grep -q ." "the fake aws saw no command other than s3 ls, cp or sync"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
