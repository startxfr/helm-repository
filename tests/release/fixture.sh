#!/usr/bin/env bash
# Shared fixture of tests/release/explicit-paths.sh and tests/release/signed-tags.sh: a throw-away git repository with the real
# .tools/cli, isolated from the workstation (temporary HOME and GNUPGHOME, AWS_* unset, AWS config files set to /dev/null) and fake aws,
# helm (unless FIXTURE_REAL_HELM=yes), git (it refuses and logs every push) and, unless FIXTURE_REAL_GPG=yes, gpg first on PATH. The config of the
# repository has SXHELM_SIGN disabled and no pinned key. Source it, then call mkrepo and run.
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
REALGIT=$(command -v git) || { echo "FAIL git is not installed"; exit 1; }
command -v yq >/dev/null 2>&1 || { echo "FAIL yq is not installed"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL python3 is not installed"; exit 1; }
W=$(mktemp -d)
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
# grep that reads the whole input before it answers. `producer | grep -q` ends the producer with SIGPIPE when grep stops at the first match, and under
# pipefail the pipeline then fails (or, negated with !, passes) depending on timing: a check must not depend on that.
grepq() { local in; in=$(cat); grep "$@" <<<"$in"; }

for v in $(compgen -e | grep '^AWS_' || true); do unset "$v"; done
export HOME=$W/home GNUPGHOME=$W/gnupg AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null AWS_EC2_METADATA_DISABLED=true
mkdir -p "$HOME" "$GNUPGHOME" "$W/bin" "$W/tmp"; chmod 700 "$GNUPGHOME"
# fixture-pkg NAME VERSION OUT (DL1b v5): the package of a chart of the fixture, deterministic: the same bytes for the same name and version. Its sha256 is
# the digest that the fixture's committed index records (fixture_digest), and the fake helm vendors these bytes into charts/ at a dependency update, so the
# production check of the vendored set (vendor-verify.py) runs unchanged on the fixture.
cat > "$W/bin/fixture-pkg" <<'PKG'
#!/usr/bin/env bash
# fixture-pkg NAME VERSION OUT: the package of a chart of the fixture (deterministic)
set -euo pipefail
src=$(mktemp -d); trap 'rm -rf "$src"' EXIT
mkdir -p "$src/$1"
printf 'apiVersion: v2\nname: %s\nversion: %s\n' "$1" "$2" > "$src/$1/Chart.yaml"
tar --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner -cf - -C "$src" "$1" | gzip -n > "$3"
PKG
chmod +x "$W/bin/fixture-pkg"
# fixture_digest NAME VERSION: the sha256 of the fixture package of NAME VERSION (what the committed index of the fixture records for it)
fixture_digest() { "$W/bin/fixture-pkg" "$1" "$2" "$W/pkg-$1-$2.tgz" && sha256sum "$W/pkg-$1-$2.tgz" | cut -d' ' -f1; }
# the run log of a release (sx-release-*.log) is created in TMPDIR: keep it in the directory the trap of the test removes
export TMPDIR=$W/tmp
: > "$W/aws.log"; : > "$W/helm.log"; : > "$W/gpg.log"; : > "$W/push.log"
cat > "$W/bin/aws" <<S
#!/usr/bin/env bash
echo "aws \$*" >> "$W/aws.log"
exit 0
S
if [[ "${FIXTURE_REAL_GPG:-no}" != "yes" ]]; then
cat > "$W/bin/gpg" <<S
#!/usr/bin/env bash
echo "gpg \$*" >> "$W/gpg.log"
exit 1
S
fi
if [[ "${FIXTURE_REAL_HELM:-no}" != "yes" ]]; then
cat > "$W/bin/helm" <<S
#!/usr/bin/env bash
echo "helm \$*" >> "$W/helm.log"
if [[ "\$1 \$2" == "repo index" ]]; then
  # FAKE_HELM_INDEX_<repository>, when set, is the index of that repository (the last part of --url), else FAKE_HELM_INDEX
  url=""; prev=""
  for a in "\$@"; do [[ "\$prev" == --url ]] && url=\$a; prev=\$a; done
  sub=\${url##*/}; var=FAKE_HELM_INDEX_\$sub; src=\${!var:-\${FAKE_HELM_INDEX:-}}
  if [[ -n "\$src" ]]; then cp "\$src" "\${@: -1}/index.yaml"; else printf "apiVersion: v1\\nentries: {}\\n" > "\${@: -1}/index.yaml"; fi
fi
[[ "\$1 \$2" == "repo index" && -n "\${FAKE_HELM_FAIL:-}" ]] && exit 1
if [[ "\$1 \$2" == "dependency update" ]]; then
  # DL1b v5: each dependency of the chart, at the pin of its Chart.yaml, is vendored into charts/ as the fixture package of that name and version (its
  # digest is the committed one). FAKE_VENDOR_TAMPER=<name>-<version> gives that one package other bytes: the refusal of the wave path.
  dir=\${@: -1}
  while read -r dn dv; do
    mkdir -p "\$dir/charts"
    "$W/bin/fixture-pkg" "\$dn" "\$dv" "\$dir/charts/\$dn-\$dv.tgz" || exit 1
    [[ "\$dn-\$dv" == "\${FAKE_VENDOR_TAMPER:-}" ]] && printf 'other bytes' >> "\$dir/charts/\$dn-\$dv.tgz"
  done < <(python3 -I -c 'import sys, yaml
d = yaml.safe_load(open(sys.argv[1])) or {}
for x in d.get("dependencies") or []:
    print(x["name"], x["version"])' "\$dir/Chart.yaml" 2>/dev/null)
  exit 0
fi
if [[ "\$1" == "package" ]]; then
  name=\$2; version=\$(sed -n 's/^version: *//p' "\$name/Chart.yaml" | tr -d '"')
  tar czf "\$name-\$version.tgz" "\$name"
  [[ "\$*" == *--sign* ]] && echo "fake provenance" > "\$name-\$version.tgz.prov"
fi
exit 0
S
fi
cat > "$W/bin/git" <<S
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == "push" ]] && { echo "git \$*" >> "$W/push.log"; [[ -n "\${FAKE_GIT_PUSH_FAIL:-}" ]] && exit 1; exit 0; }; [[ "\$a" == "reset" && -n "\${FAKE_GIT_RESET_FAIL:-}" ]] && exit 1; [[ "\$a" == "reset" && -n "\${FAKE_GIT_RESET_MIXED_FAIL:-}" && " \$* " != *" --soft "* ]] && exit 1; [[ "\$a" == "diff-tree" && -n "\${FAKE_GIT_DIFFTREE_FAIL:-}" ]] && exit 1; [[ "\$a" == "--no-renames" && -n "\${FAKE_GIT_NORENAMES_FAIL:-}" ]] && exit 1; [[ "\$a" == "commit" && -n "\${FAKE_GIT_COMMIT_EXIT1:-}" ]] && { "$REALGIT" "\$@"; exit 1; }; done
exec "$REALGIT" "\$@"
S
if [[ "${FIXTURE_S3:-no}" == "yes" ]]; then
  # a bucket that is a directory, for aws and curl (tests/release/fake-s3.py): the objects are kept, every aws call is logged
  export FAKE_S3_DIR="$W/s3" FAKE_AWS_LOG="$W/aws.log" FAKE_SERVED="$W/served"
  mkdir -p "$FAKE_S3_DIR/sx-helm-repository-prod" "$FAKE_SERVED"
  printf '#!/usr/bin/env bash\nexec python3 -I "%s/tests/release/fake-s3.py" aws "$@"\n' "$ROOT" > "$W/bin/aws"
  printf '#!/usr/bin/env bash\nexec python3 -I "%s/tests/release/fake-s3.py" curl "$@"\n' "$ROOT" > "$W/bin/curl"
fi
chmod +x "$W/bin/"*
G() { "$REALGIT" -C "$W/repo" "$@"; }

mkrepo() {
  local r   # the remote loop below writes r: bash functions share the names of their callers, a caller's r is kept
  # a new repository is a new bucket: a release uploads packages that a published object of an earlier test (other bytes, same name) would refuse
  if [[ -n "${FAKE_S3_DIR:-}" ]]; then rm -rf "$FAKE_S3_DIR"; mkdir -p "$FAKE_S3_DIR/sx-helm-repository-prod"; fi
  rm -rf "$W/repo"; mkdir -p "$W/repo/.tools" "$W/repo/charts/demo/templates" "$W/repo/charts/other" "$W/repo/docs/charts" "$W/repo/docs/repos/stable" "$W/repo/.reposync/stable" "$W/repo/.reposync/21"
  for f in cli cli-s3 config bump-pins.py history-prune.py index-guard.py release-status.py vendor-verify.py dependency-repos.py; do cp "$ROOT/.tools/$f" "$W/repo/.tools/$f"; done
  # the tests build their own keys: no package signing and no pinned key unless a test asks for them
  sed -i 's/^SXHELM_SIGN=.*/SXHELM_SIGN="disabled"/; s/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY=""/' "$W/repo/.tools/config"
  echo 21.3.1 > "$W/repo/.tools/repo-release"
  # FIXTURE_INDEX=yes: the committed index of the main release that the release gates read (nothing is published yet)
  [[ -n "${FIXTURE_INDEX:-}" ]] && { mkdir -p "$W/repo/docs/repos/21"; printf "apiVersion: v1\nentries: {}\n" > "$W/repo/docs/repos/21/index.yaml"; }
  printf 'charts/*/charts\ncharts/*/Chart.lock\n.reposync/*\ncharts/demo/ignored.env\n' > "$W/repo/.gitignore"
  for c in demo other; do
    printf 'apiVersion: v2\nname: %s\ndescription: test\ntype: application\nversion: 21.3.1\nappVersion: "1"\n' "$c" > "$W/repo/charts/$c/Chart.yaml"
    printf '# %s\n\n## History\n\n| Release | Date | Description |\n| ------- | ---- | ----------- |\n| 21.3.1 | 2026-01-01 | Create chart %s |\n' "$c" "$c" > "$W/repo/charts/$c/README.md"
    echo "key: value" > "$W/repo/charts/$c/values.yaml"
    cp "$W/repo/charts/$c/README.md" "$W/repo/docs/charts/$c.md"
  done
  echo "badge latest-v21.3.1" > "$W/repo/README.md"; echo "badge latest-v21.3.1" > "$W/repo/docs/index.md"
  # public keys of the repository for a test that checks a signature against docs/pgp_keys.asc (a file given by the test, never a real key of the owner)
  [[ -n "${FIXTURE_PGP_KEYS:-}" ]] && cp "$FIXTURE_PGP_KEYS" "$W/repo/docs/pgp_keys.asc"
  G init -q -b devel && G config user.name test && G config user.email test@example.com && G config commit.gpgsign false && G config tag.gpgsign false
  G add -A && G commit -q -m "base" && G branch master && G branch stable
  # FIXTURE_REMOTES=yes: two empty bare remotes, readable: a release checks that its version is not a tag there (a tag is never reused)
  [[ -n "${FIXTURE_REMOTES:-}" ]] && for r in origin gitlab; do rm -rf "$W/remote-$r.git"; "$REALGIT" init -q --bare "$W/remote-$r.git"; G remote remove "$r" 2>/dev/null; G remote add "$r" "$W/remote-$r.git"; done
  return 0
}
# run <function> [args] inside the fixture, with the real cli sourced
run() (
  cd "$W/repo" || exit 99
  set +u  # the cli is written for a shell without nounset (sx-helm)
  export PROJECT_PATH=$W/repo PROJECT_LIBPATH=$W/repo/.tools PROJECT_CHARTPATH=$W/repo/charts INTERACTIVE=${INTERACTIVE:-false} PATH="$W/bin:$PATH"
  # shellcheck source=/dev/null
  source "$PROJECT_LIBPATH/cli"; source "$PROJECT_LIBPATH/cli-s3"
  "$@"
)
files_of_head() { G show --name-only --format= HEAD | sort | tr '\n' ' '; }
calls() { wc -l < "$1" | tr -d ' '; }
reset_logs() { : > "$W/aws.log"; : > "$W/helm.log"; : > "$W/push.log"; }
