#!/usr/bin/env bash
# Patch check: one patch file against one base commit of this repository.
# Usage: .tools/quality/patch-check.sh <patch> <base-commit>
#
# Prints the sha256 and the patch-id of the file, then checks it on a clean `git archive` of the base commit
# (never the working copy):
#   - the patch is resolved to an absolute path first: the hash and the apply read the same file;
#   - the work directory must not be inside a git work tree (git apply would ignore the paths there and the
#     check would pass on a patch that does not apply);
#   - git apply --check, then git apply, on that archive; the patch must change at least one file;
#   - a renamed, copied, symlink or unusual-mode entry fails the check (review it by hand);
#   - the README of every changed chart equals its copy in docs/charts/ (cmp);
#   - with CI_CHECK=1: ci-check static and conventions, RUN FROM THE PATCHED TREE. This EXECUTES repository code
#     (ci-check.sh and what it calls), with your environment and credentials. It is refused when the patch touches
#     .github/, .gitlab*, .tools/, tests/, Makefile, sx-helm or .githooks, or sets a mode other than 100644. Run it under
#     .tools/sandbox with KUBECONFIG=/dev/null, and only on a patch that has already been reviewed;
#   - with EXPECT_SHA256=<sha> or EXPECT_PATCH_ID=<id>: the file must be the one that was reviewed.
#
# Read only: nothing is written in the repository, nothing is committed, tagged, pushed or uploaded.
# Work files go to $QUALITY_WORK (default ${TMPDIR:-/tmp}/helm-quality) and are removed at the end unless KEEP=1.
# Exit 0 when every check passes, 1 otherwise.
set -uo pipefail

PATCH=${1:?usage: patch-check.sh <patch> <base-commit>}
BASE=${2:?usage: patch-check.sh <patch> <base-commit>}
case $BASE in -*) echo "FAIL the base commit must not start with a dash"; exit 1 ;; esac
PATCH=$(realpath -e -- "$PATCH") || { echo "FAIL cannot resolve the patch path $1"; exit 1; }
[[ -r $PATCH && -s $PATCH ]] || { echo "FAIL cannot read, or the file is empty: $PATCH"; exit 1; }
REPO=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "FAIL not inside the repository"; exit 1; }
git -C "$REPO" cat-file -e "$BASE^{commit}" 2>/dev/null || { echo "FAIL $BASE is not a commit of this repository"; exit 1; }

ROOT=$(realpath -m -- "${QUALITY_WORK:-${TMPDIR:-/tmp}/helm-quality}") || exit 1
mkdir -p "$ROOT" || exit 1
WORK=$(mktemp -d "$ROOT/patch-check.XXXXXX") || exit 1
trap '[[ -n ${KEEP:-} ]] || rm -rf "$WORK"' EXIT
rc=0
fail() { echo "FAIL $*"; rc=1; }

if git -C "$WORK" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "FAIL the work directory $WORK is inside a git work tree: set QUALITY_WORK or TMPDIR outside any repository"
  exit 1
fi

# the checks below read a private copy of the patch, not the caller's file (a shared /tmp can change under us)
cp -- "$PATCH" "$WORK/patch" || { echo "FAIL cannot copy the patch into the work directory"; exit 1; }
PATCH="$WORK/patch"

SHA=$(sha256sum "$PATCH" | cut -d' ' -f1)
PID=$(git -C "$REPO" patch-id --stable < "$PATCH" | cut -d' ' -f1)
echo "patch    $PATCH"
echo "sha256   $SHA"
echo "patch-id $PID"
echo "base     $(git -C "$REPO" rev-parse --short "$BASE^{commit}")"
[[ -n ${EXPECT_SHA256:-} && $SHA != "$EXPECT_SHA256" ]] && fail "sha256 is not EXPECT_SHA256"
[[ -n ${EXPECT_PATCH_ID:-} && $PID != "$EXPECT_PATCH_ID" ]] && fail "patch-id is not EXPECT_PATCH_ID"

# entries that the checks cannot read safely: symlinks and renames always; modes other than 100644 counted for CI_CHECK
if grep -qE '^(new file mode|new mode) 120000$' "$PATCH"; then fail "the patch adds or changes a symlink: review it by hand"; exit 1; fi
if grep -qE '^(rename|copy) (from|to) ' "$PATCH"; then fail "a renamed or copied file is in the patch (a pure rename has no numstat path): review it by hand"; exit 1; fi
# every mode the patch sets must be 100644 (git apply makes any other mode executable here)
EXEC_MODE=$(grep -E '^(new file mode|new mode) ' "$PATCH" | grep -vcE '^(new file mode|new mode) 100644$')

# 1. the patch applies on the base
mkdir -p "$WORK/tree"
git -C "$REPO" archive --end-of-options "$BASE" | tar -x -C "$WORK/tree" || { echo "FAIL git archive $BASE"; exit 1; }
cd "$WORK/tree" || exit 1
if git apply --check "$PATCH" 2> "$WORK/apply.err"; then
  echo "ok   git apply --check on the base"
  git apply "$PATCH" || { fail "git apply"; exit 1; }
else
  fail "git apply --check: $(head -n 3 "$WORK/apply.err")"
  exit 1
fi

# 2. each changed file: its size, and the README of a chart against its docs copy
git apply --numstat -z "$PATCH" > "$WORK/numstat" || { fail "git apply --numstat"; exit 1; }
files=0; added=0; deleted=0; : > "$WORK/paths"
while IFS= read -r -d '' rec; do
  [[ -n $rec ]] || continue
  a=${rec%%$'\t'*}; r=${rec#*$'\t'}; d=${r%%$'\t'*}; path=${r#*$'\t'}
  if [[ -z $path ]]; then fail "a renamed or copied file is in the patch: review it by hand"; exit 1; fi
  files=$((files + 1))
  [[ $a == - ]] || added=$((added + a)); [[ $d == - ]] || deleted=$((deleted + d))
  printf '%s\0' "$path" >> "$WORK/paths"
  if [[ $path =~ ^charts/([^/]+)/README\.md$ ]]; then
    doc="docs/charts/${BASH_REMATCH[1]}.md"
    if [[ ! -f $doc ]]; then
      echo "note $path has no copy $doc"
    elif cmp -s "$path" "$doc"; then
      echo "ok   $path == $doc"
    else
      fail "$path differs from $doc"
    fi
  fi
done < "$WORK/numstat"
if (( files == 0 )); then fail "the patch changes no file"; exit 1; fi
echo "files    $files changed (+$added -$deleted)"

# 3. ci-check (optional): it runs code of the patched tree, see the header
if [[ -n ${CI_CHECK:-} ]]; then
  refused=""
  while IFS= read -r -d '' p; do
    case $p in
      .github/*|.gitlab*|.tools/*|tests/*|Makefile|sx-helm|.githooks/*) refused="$refused $p" ;;
    esac
  done < "$WORK/paths"
  if (( EXEC_MODE > 0 )); then refused="$refused (a mode other than 100644)"; fi
  if [[ -n $refused ]]; then
    fail "CI_CHECK refused: the patch touches code that ci-check would run:$refused"
  else
    for mode in static conventions; do
      if bash .github/scripts/ci-check.sh "$mode" > "$WORK/ci-$mode.log" 2>&1; then
        echo "ok   ci-check $mode"
      else
        fail "ci-check $mode, last lines:"; tail -n 5 "$WORK/ci-$mode.log"
      fi
    done
  fi
fi

[[ $rc == 0 ]] && echo "RESULT PASS" || echo "RESULT FAIL"
exit $rc
