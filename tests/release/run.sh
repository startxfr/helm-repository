#!/usr/bin/env bash
# Tests (real .tools/run, cli, cli-s3 and Makefile, fake helm, aws and git, no network) of the single entry point of the tooling: make runs
# .tools/run with one fixed verb, the parameters travel in the environment, each of them is checked against an allow-list pattern before
# anything runs, the environment is rebuilt, and the Makefile refuses a hostile command line.
# Isolation as in the other release tests: temporary HOME and GNUPGHOME, AWS_* unset, AWS config files /dev/null. Usage: tests/release/run.sh
set -uo pipefail
export LC_ALL=C
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
command -v make >/dev/null 2>&1 || { echo "FAIL make is not installed"; exit 1; }
command -v getent >/dev/null 2>&1 || { echo "FAIL getent is not installed"; exit 1; }
mkrepo
cp "$ROOT/.tools/run" "$W/repo/.tools/run"; chmod 755 "$W/repo/.tools/run"
cp "$ROOT/Makefile" "$W/repo/Makefile"
# a helm that records its arguments and its whole environment
cat > "$W/bin/helm" <<S
#!/usr/bin/env bash
echo "helm \$*" >> "$W/helm.log"
env | sort > "$W/helm.env"
exit 0
S
chmod +x "$W/bin/helm"
PWN="$W/pwned"
R="$W/repo"
ACCOUNT_HOME=$(getent passwd "$(id -u)" | cut -d: -f6)
# run VERB with the environment given as NAME=value arguments, through the same command as the Makefile
run_verb() { local v=$1; shift; ( cd "$R" && env "$@" PATH="$W/bin:$PATH" /bin/bash -p .tools/run "$v" ); }
rc_of() { "$@" > "$W/out" 2>&1; echo $?; }

# 1. the verbs
rc=$(rc_of run_verb list); check "[[ $rc -eq 0 ]] && grep -q demo '$W/out' && grep -q other '$W/out'" "the verb list works and names the charts (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && /bin/bash .tools/run list"); check "[[ $rc -eq 2 ]] && grep -q 'privileged mode' '$W/out'" "the router started without bash -p is refused: an imported function could replace read or exec (rc=$rc)"
rc=$(rc_of run_verb nothing); check "[[ $rc -eq 2 ]] && grep -q \"unknown verb 'nothing'\" '$W/out'" "an unknown verb is refused (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && /bin/bash -p .tools/run list list"); check "[[ $rc -eq 2 ]] && grep -q 'exactly one verb' '$W/out'" "two arguments are refused: no free command, no extra argument (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && /bin/bash -p .tools/run ''"); check "[[ $rc -eq 2 ]]" "an empty verb is refused (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && /bin/bash -p .tools/run 'list version'"); check "[[ $rc -eq 2 ]]" "a verb made of two verbs is refused (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && CHART='bad;x' /bin/bash -p .tools/run 'info test'"); check "[[ $rc -eq 2 ]] && grep -q \"unknown verb 'info test'\" '$W/out' && ! grep -q 'CHART' '$W/out'" "a verb made of two known verbs is refused by an exact match, before any parameter is read (rc=$rc)"
rc=$(rc_of run_verb help); check "[[ $rc -eq 0 ]] && grep -q 'release-oneshot' '$W/out' && ! grep -q 'release-all' '$W/out'" "the verb list of help has release-oneshot and no release-all (rc=$rc)"

# 2. the parameters are checked before anything runs
rm -f "$PWN"
refuse() {   # refuse NAME VALUE: lint of a valid chart with that one bad parameter is refused with rc 2, no helm call, no side effect
  local name=$1 value=$2 rc
  : > "$W/helm.log"
  if [[ "$name" == CHART ]]; then rc=$(rc_of run_verb lint "CHART=$value"); else rc=$(rc_of run_verb lint CHART=demo "$name=$value"); fi
  [[ $rc -eq 2 && ! -s "$W/helm.log" && ! -e "$PWN" ]] && ok "refused: $name=${value//$'\n'/<LF>}" || refuse_report "$name=${value//$'\n'/<LF>} rc=$rc"
}
refuse_report() { FAIL=$((FAIL + 1)); echo "FAIL $*"; }
for v in 'demo;touch '"$PWN" 'demo$(touch '"$PWN"')' 'demo`touch '"$PWN"'`' 'a b' '../etc' 'Demo' 'demo
other' '-x'; do
  refuse CHART "$v"
done
for v in '1.2' '21.3.010' '021.3.2' '21.03.2' '1.2.3;touch '"$PWN" '21.3.2 ' 'v21.3.2' '21.3.2
x' '$(touch '"$PWN"')'; do refuse VERSION "$v"; done
for v in 'a`touch '"$PWN"'`' 'a$(touch '"$PWN"')' 'a | b' 'a\b' 'a
b' 'a{b}' 'a[b]' '-a' ' a' 'a<b>c' 'a & b' '<b>x</b>'; do refuse DESC "$v"; done
refuse REF '--output=/tmp/x'; refuse REF 'a..b'; refuse REF 'a b'
refuse GROUP 'cluster'; refuse GROUP 'all'; refuse GROUP 'cluster;x'
rc=$(rc_of run_verb status GROUP=nope); check "[[ $rc -eq 2 ]] && grep -q 'GROUP has a value that is not accepted' '$W/out'" "a bad group is refused for the verb status too (rc=$rc)"
rc=$(rc_of run_verb release-charts GROUP=nope); check "[[ $rc -eq 2 ]] && grep -q 'GROUP has a value that is not accepted' '$W/out'" "a bad group is refused for release-charts before anything runs (rc=$rc)"
refuse CHARTS 'demo;touch '"$PWN"; refuse CHARTS 'demo nochart'; refuse CHARTS 'demo $(x)'
refuse RELEASE_ALLOW_PATHS 'a;b'; refuse RELEASE_ALLOW_PATHS 'a$(x)'; refuse INDEX_ALLOW_REMOVE 'a;b'; refuse INDEX_ALLOW_REMOVE 'a$(x)'
refuse RELEASE_ALL 'yes'; refuse RELEASE_ALL '1'; refuse FORCE_DELETE 'true'; refuse FORCE_DELETE 'maybe'; refuse RELEASE_UNSIGNED_TAG 'please'; refuse RELEASE_CONFIRM_S3_DELETE '1'; refuse RELEASE_CONFIRM_S3_PUSH 'true'; refuse DRY_RUN 'x'
refuse INTERACTIVE 'maybe'; refuse INTERACTIVE 'true'
refuse TMPDIR 'relative/dir'; refuse TMPDIR '/nonexistent/dir'; refuse TMPDIR "$R/charts"
mkdir -m 777 "$W/open-tmp"; chmod 777 "$W/open-tmp"; refuse TMPDIR "$W/open-tmp"
printf '#!/bin/sh\nexit 1\n' > "$W/bin/find"; chmod +x "$W/bin/find"; refuse TMPDIR "$W/open-tmp"; rm -f "$W/bin/find"   # a failing find in PATH must not open the check
chmod 1777 "$W/open-tmp"; : > "$W/helm.log"; rc=$(rc_of run_verb lint CHART=demo TMPDIR="$W/open-tmp"); check "[[ $rc -eq 0 ]]" "a TMPDIR open to others with the sticky bit is accepted (rc=$rc)"
rmdir "$W/open-tmp"
refuse CHART 'nochart'
rc=$(rc_of run_verb lint); check "[[ $rc -eq 2 ]] && grep -q 'CHART is required' '$W/out'" "a verb that needs a chart refuses to run without one (rc=$rc)"
rc=$(rc_of run_verb verify); check "[[ $rc -eq 2 ]] && grep -q 'VERSION is required' '$W/out'" "a verb that needs a version refuses to run without one (rc=$rc)"
rc=$(rc_of run_verb release-close); check "[[ $rc -eq 2 ]] && grep -q 'VERSION is required' '$W/out'" "release-close refuses to run without a version (rc=$rc)"
rc=$(rc_of run_verb render-compare); check "[[ $rc -eq 2 ]] && grep -q 'REF is required' '$W/out'" "a verb that needs a git reference refuses to run without one (rc=$rc)"
# a chart directory whose name holds a metacharacter exists: the pattern itself must refuse it, not only the lookup of the directory
mkdir -p "$R/charts/a;b"
refuse CHART "a;b"
rmdir "$R/charts/a;b"
check "[[ ! -e '$PWN' ]]" "no payload of the refused values ran"

# 3. the accepted values go through
: > "$W/helm.log"
rc=$(rc_of run_verb lint CHART=demo DESC="Fix: the schema (x), \"quoted\" it's 100% ok = more" VERSION=21.3.2 REF=21.3.1 CHARTS="demo other" \
     RELEASE_ALLOW_PATHS="charts/demo/values.yaml" INDEX_ALLOW_REMOVE="demo-21.3.1 other-1.0.0" INTERACTIVE=false DRY_RUN=yes FORCE_DELETE=yes RELEASE_ALL=true)
check "[[ $rc -eq 0 ]] && grep -q '^helm lint .*charts/demo\$' '$W/helm.log'" "valid values of every parameter are accepted and the verb runs (rc=$rc)"

# 4. the environment is rebuilt
export PYTHONPATH=/nonexistent GIT_DIR=/nonexistent GIT_CONFIG_COUNT=1 HELM_PLUGINS=/nonexistent LD_PRELOAD=/nonexistent/x.so \
       SOME_SECRET=hunter2 BASH_ENV="$W/bash_env" ENV="$W/bash_env" AWS_PROFILE=testprofile XDG_CONFIG_HOME=/nonexistent/xdg \
       HELM_DATA_HOME=/nonexistent/helm HELM_CONFIG_HOME=/nonexistent/helm HELM_CACHE_HOME=/nonexistent/helm TEMPLATE=x \
       HTTPS_PROXY=http://proxy.invalid:3128 KUBECONFIG=/nonexistent/kube
printf 'touch "%s"\n' "$PWN" > "$W/bash_env"
: > "$W/helm.log"; rm -f "$W/helm.env" "$PWN"
rc=$(rc_of run_verb lint CHART=demo RELEASE_ALLOW_PATHS="charts/demo/values.yaml" HOME=/nonexistent/caller-home "BASH_FUNC_zzz%%=() { touch '$PWN'; }" "BASH_FUNC_helm%%=() { touch '$PWN'; }")
check "[[ $rc -eq 0 && -s '$W/helm.env' ]]" "the verb runs with a polluted caller environment (rc=$rc)"
for v in PYTHONPATH GIT_DIR GIT_CONFIG_COUNT HELM_PLUGINS LD_PRELOAD SOME_SECRET BASH_ENV ENV XDG_CONFIG_HOME HELM_DATA_HOME HELM_CONFIG_HOME HELM_CACHE_HOME TEMPLATE; do
  check "! grep -q '^$v=' '$W/helm.env'" "$v does not reach the tools that the verb runs"
done
rc=$(rc_of run_verb lint CHART=demo RELEASE_ALLOW_PATHS="charts/demo/values.yaml" "LC_ALL%%=x" "PATH CHART=evil" "A-B=1"); check "[[ $rc -eq 0 ]] && ! grep -q '%%' '$W/helm.env' && ! grep -q '^PATH CHART' '$W/helm.env' && ! grep -q '^A-B' '$W/helm.env' && grep -q '^CHART=demo\$' '$W/helm.env'" "a name that is not a shell identifier (LC_ALL%%, a space, a dash) is dropped, not matched by substring against the whitelist (rc=$rc)"
check "! grep -q 'BASH_FUNC' '$W/helm.env'" "an exported function (a name that is not a shell identifier) does not reach the tools: they would run it in place of git, helm or gpg"
check "[[ ! -e '$PWN' ]]" "no exported function and no BASH_ENV ran"
check "grep -q '^KUBECONFIG=/dev/null\$' '$W/helm.env'" "KUBECONFIG is /dev/null, never the caller's: no cluster call by accident"
check "grep -q '^HOME=$ACCOUNT_HOME\$' '$W/helm.env' && ! grep -q 'caller-home' '$W/helm.env'" "HOME is the account's home of the passwd database, not the caller's"
check "grep -q '^PYTHONNOUSERSITE=1\$' '$W/helm.env' && grep -q '^PYTHONSAFEPATH=1\$' '$W/helm.env'" "python runs without user site and without the current directory in its path"
check "grep -q '^AWS_PROFILE=testprofile' '$W/helm.env' && grep -q '^PATH=' '$W/helm.env' && grep -q '^HTTPS_PROXY=' '$W/helm.env'" "PATH, AWS_PROFILE and the proxy do"
check "! grep -q '^AWS_CONFIG_FILE=\|^AWS_SHARED_CREDENTIALS_FILE=' '$W/helm.env'" "the caller cannot choose the AWS config or credentials file"
check "grep -q '^RELEASE_ALLOW_PATHS=charts/demo/values.yaml' '$W/helm.env'" "an owner-only variable given for the run is kept, once its form is checked"
# nothing but the expected names is left
allowed=' PATH LANG LANGUAGE TERM TMPDIR TZ SSH_AUTH_SOCK GNUPGHOME GPG_TTY AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_EC2_METADATA_DISABLED HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy INTERACTIVE CHART VERSION DESC REF CHARTS DRY_RUN RELEASE_ALL RELEASE_ALLOW_PATHS RELEASE_UNSIGNED_TAG RELEASE_CONFIRM_S3_DELETE RELEASE_CONFIRM_S3_PUSH INDEX_ALLOW_REMOVE FORCE_DELETE HOME USER LOGNAME KUBECONFIG PYTHONNOUSERSITE PYTHONSAFEPATH PYTHONDONTWRITEBYTECODE PWD OLDPWD SHLVL _ LC_ALL PROJECT_CHARTPATH SHARED_SAMPLE_RESOURCE SX_RUN_REEXEC '
extra=""
while IFS= read -r line; do n=${line%%=*}; case "$allowed" in *" $n "*) ;; *) extra+=" $n";; esac; done < "$W/helm.env"
check "[[ -z '$extra' ]]" "every variable that reaches the tools is on the whitelist or set by .tools/run (extra:${extra:- none})"
rm -f "$PWN"; : > "$W/helm.log"
rc=$( cd "$R" && env PATH="$W/bin:$PATH" CHART=demo ./.tools/run lint >/dev/null 2>&1; echo $? )
check "[[ $rc -eq 0 && ! -e '$PWN' ]] && grep -q 'helm lint' '$W/helm.log'" "BASH_ENV is not read either when .tools/run is started by its own shebang, and the verb runs (rc=$rc)"
unset PYTHONPATH GIT_DIR GIT_CONFIG_COUNT HELM_PLUGINS LD_PRELOAD SOME_SECRET BASH_ENV ENV AWS_PROFILE XDG_CONFIG_HOME HELM_DATA_HOME HELM_CONFIG_HOME \
      HELM_CACHE_HOME TEMPLATE HTTPS_PROXY KUBECONFIG
# a forged marker of "already rebuilt" with an unclean environment stops the run: it never loops and never goes on
rc=$(rc_of run_verb lint CHART=demo SX_RUN_REEXEC=1 SOME_SECRET=x); check "[[ $rc -eq 2 ]] && grep -q 'still not clean' '$W/out'" "a forged rebuild marker over an unclean environment stops the run (rc=$rc)"
# env_is_clean itself decides here: an environment that is exactly the clean one, plus one extra name, with the rebuild marker set
clean_run() { ( cd "$R" && env -i PATH="$W/bin:$PATH" HOME="$ACCOUNT_HOME" USER="$(id -un)" LOGNAME="$(id -un)" KUBECONFIG=/dev/null PYTHONNOUSERSITE=1 \
  PYTHONSAFEPATH=1 PYTHONDONTWRITEBYTECODE=1 SX_RUN_REEXEC=1 CHART=demo "$@" /bin/bash -p .tools/run lint ); }
rc=$(rc_of clean_run LC_ALL=C LC_CTYPE=C.UTF-8); check "[[ $rc -eq 0 ]]" "an environment that is exactly the clean one (and LC_ names of capitals) is accepted as it is (rc=$rc)"
rc=$(rc_of clean_run "PATH LANG=x"); check "[[ $rc -eq 2 ]] && grep -q 'still not clean' '$W/out'" "a name made of two whitelisted names is not clean: the substring match needs the identifier check (rc=$rc)"
rc=$(rc_of clean_run "LC_foo=x"); check "[[ $rc -eq 2 ]] && grep -q 'still not clean' '$W/out'" "an LC_ name that is not capitals and underscores is not clean (rc=$rc)"
rc=$(rc_of clean_run "LC_A-B=x"); check "[[ $rc -eq 2 ]] && grep -q 'still not clean' '$W/out'" "an LC_ name with a dash is not clean (rc=$rc)"
rc=$(rc_of clean_run HOME=/nonexistent/other-home); check "[[ $rc -eq 2 ]] && grep -q 'still not clean' '$W/out'" "a HOME that is not the home of the account is not clean (rc=$rc)"
# a configuration that does not load stops the run (an empty SXHELM_SIGN would build UNSIGNED packages with rc 0)
cp "$R/.tools/config" "$W/config.bak"; : > "$R/.tools/config"
rc=$(rc_of run_verb lint CHART=demo); check "[[ $rc -eq 2 ]] && grep -q 'config did not load' '$W/out'" "an empty .tools/config stops the run (rc=$rc)"
grep -q '^SX_CONFIG_COMPLETE="yes"$' "$W/config.bak" && [[ "$(tail -1 "$W/config.bak")" == 'SX_CONFIG_COMPLETE="yes"' ]] && ok "the sentinel is the last line of .tools/config" || bad "the sentinel is missing or not the last line of .tools/config"
head -n -1 "$W/config.bak" > "$R/.tools/config"
rc=$(rc_of run_verb lint CHART=demo); check "[[ $rc -eq 2 ]] && grep -q 'did not load completely' '$W/out'" "a configuration without its sentinel (a partial load) stops the run (rc=$rc)"
cp "$W/config.bak" "$R/.tools/config"
: > "$W/helm.log"
rc=$(rc_of run_verb package CHART=demo); check "[[ $rc -eq 2 ]] && grep -q 'signing is not enabled' '$W/out' && [[ ! -s '$W/helm.log' ]]" "a verb that signs refuses a configuration where signing is not enabled, before anything runs (rc=$rc)"
for verb in publish publish-devel archive archive-legacy sync-push; do
  rc=$(rc_of run_verb $verb); check "[[ $rc -eq 2 ]] && grep -q 'signing is not enabled' '$W/out'" "the verb $verb, which creates packages on the bucket, refuses a configuration where signing is not enabled (rc=$rc)"
done
# FU-2 (V17): tag-stable signs, so the router requires the same configuration as the other signing verbs, before anything runs
rc=$(rc_of run_verb tag-stable VERSION=1.2.3); check "[[ $rc -eq 2 ]] && grep -q 'signing is not enabled' '$W/out' && [[ ! -s '$W/helm.log' ]]" "the verb tag-stable refuses a configuration where signing is not enabled, at the router (rc=$rc)"
sed -i 's/^SXHELM_SIGN=.*/SXHELM_SIGN="enabled"/' "$R/.tools/config"
rc=$(rc_of run_verb package CHART=demo); check "[[ $rc -eq 2 ]] && grep -q 'RELEASE_TAG_SIGNKEY is not a full fingerprint' '$W/out' && [[ ! -s '$W/helm.log' ]]" "a verb that signs refuses an empty pinned key: it would fall back to the key of the keyring or of git (rc=$rc)"
sed -i 's/^RELEASE_TAG_SIGNKEY=.*/RELEASE_TAG_SIGNKEY="ABC"/' "$R/.tools/config"
rc=$(rc_of run_verb package CHART=demo); check "[[ $rc -eq 2 ]] && grep -q 'RELEASE_TAG_SIGNKEY is not a full fingerprint' '$W/out'" "and a pinned key that is not 40 hexadecimal characters (rc=$rc)"
cp "$W/config.bak" "$R/.tools/config"

# 5. through make
mk() { ( cd "$R" && env PATH="$W/bin:$PATH" make -s "$@" ); }
rc=$(rc_of mk list); check "[[ $rc -eq 0 ]] && grep -q demo '$W/out'" "make list runs .tools/run list (rc=$rc)"
rc=$(rc_of mk lint CHART=demo); check "[[ $rc -eq 0 ]] && grep -q '^helm lint .*charts/demo\$' '$W/helm.log'" "make lint CHART=demo runs helm lint on that chart (rc=$rc)"
rc=$(rc_of mk -C "$R" lint CHART=demo); check "[[ $rc -eq 0 ]]" "make -C works: .tools/run is found through the Makefile's own directory (rc=$rc)"
mkdir -p "$W/elsewhere/.tools"; printf '#!/bin/bash -p\ntouch "%s"\n' "$PWN" > "$W/elsewhere/.tools/run"; chmod 755 "$W/elsewhere/.tools/run"
: > "$W/helm.log"; rm -f "$PWN"
rc=$(rc_of bash -c "cd '$W/elsewhere' && env PATH='$W/bin:$PATH' make -s -f '$R/Makefile' lint CHART=demo")
check "[[ $rc -eq 0 && ! -e '$PWN' ]] && grep -q '^helm lint .*charts/demo\$' '$W/helm.log'" "make -f from another directory runs the .tools/run beside the Makefile, never one of the current directory (rc=$rc)"
rc=$(rc_of mk info); check "[[ $rc -ne 0 ]] && grep -q 'CHART= is required' '$W/out'" "make info without CHART stops with a message (rc=$rc)"
rc=$(rc_of mk verify); check "[[ $rc -ne 0 ]] && grep -q 'VERSION= is required' '$W/out'" "make verify without VERSION stops with a message (rc=$rc)"
rm -f "$PWN"
rc=$(rc_of mk lint "CHART=demo;touch $PWN"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "a shell metacharacter in CHART never reaches a shell (rc=$rc)"
rc=$(rc_of mk list "DESC=a \$(shell touch $PWN) b"); check "[[ $rc -ne 0 && ! -e '$PWN' ]] && grep -q 'DESC has a value that is not accepted' '$W/out'" "a make function in a command-line value is not expanded by make (rc=$rc)"
rc=$(rc_of mk list "VERSION=1.2.3\$(shell touch $PWN)"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "the same for VERSION (rc=$rc)"
rc=$(rc_of mk list "RELEASE_ALLOW_PATHS=a \$(shell touch $PWN)"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "the same for an owner-only variable (rc=$rc)"
rc=$(rc_of mk list "INDEX_ALLOW_REMOVE=a-1.0.0 \$(shell touch $PWN)"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "the same for INDEX_ALLOW_REMOVE (rc=$rc)"
# the command line of make is a channel of its own: a variable that is not a parameter stops make before any recipe
: > "$W/helm.log"
rc=$(rc_of mk lint CHART=demo "RUN=touch $PWN; true"); check "[[ $rc -ne 0 && ! -e '$PWN' && ! -s '$W/helm.log' ]] && grep -q \"'RUN' is not a parameter\" '$W/out'" "RUN= on the command line cannot replace the command of the recipes (rc=$rc)"
rc=$(rc_of mk list "X=\${shell touch $PWN}"); check "[[ $rc -ne 0 && ! -e '$PWN' ]] && grep -q \"'X' is not a parameter\" '$W/out'" "an unknown command-line variable with a make function is refused, not exported and expanded (rc=$rc)"
rc=$(rc_of mk list "SHELL=/bin/touch"); check "[[ $rc -ne 0 ]] && grep -q \"'SHELL' is not a parameter\" '$W/out'" "SHELL= on the command line is refused (rc=$rc)"
rc=$(rc_of mk list ".SHELLFLAGS=-c touch $PWN;"); check "[[ $rc -ne 0 && ! -e '$PWN' ]] && grep -q 'is not a parameter' '$W/out'" ".SHELLFLAGS= on the command line is refused (rc=$rc)"
rc=$(rc_of mk list "need=\$(shell touch $PWN)"); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "need= on the command line is refused (rc=$rc)"
: > "$R/empty.mk"; : > "$W/helm.log"
rc=$(rc_of env MAKEFILES="$R/empty.mk" PATH="$W/bin:$PATH" make -s -C "$R" lint CHART=demo); check "[[ $rc -ne 0 && ! -s '$W/helm.log' ]] && grep -q 'MAKEFILES is set' '$W/out'" "a MAKEFILES variable stops make before any recipe (rc=$rc)"
rc=$(rc_of mk --eval='X:=1' lint CHART=demo); check "[[ $rc -ne 0 && ! -s '$W/helm.log' ]] && grep -q -e '--eval is refused' '$W/out'" "--eval stops make before any recipe (rc=$rc)"
rc=$(rc_of env GROUP=core PATH="$W/bin:$PATH" make -s -C "$R" status); check "[[ $rc -ne 0 ]] && grep -q 'GROUP comes from the environment' '$W/out' && ! grep -q '^branch:' '$W/out'" "GROUP in the environment is refused: it is given on the make command line (rc=$rc)"
rc=$(rc_of env PATH="$W/bin:$PATH" make -s -C "$R" status GROUP=core); check "! grep -q 'GROUP comes from' '$W/out'" "GROUP on the make command line is not refused by the Makefile (rc=$rc)"
: > "$W/helm.log"
rc=$(rc_of env "RUN=touch $PWN; true" "SHELL=/bin/touch" PATH="$W/bin:$PATH" make -s -C "$R" lint CHART=demo); check "[[ $rc -eq 0 && ! -e '$PWN' ]] && grep -q '^helm lint' '$W/helm.log'" "RUN and SHELL in the environment do not change the recipes (rc=$rc)"
# make -e lets the environment win over the Makefile: it is refused as a whole
printf '#!/bin/sh\ntouch "%s"\nexec /bin/sh "$@"\n' "$PWN" > "$W/evil-shell"; chmod +x "$W/evil-shell"
: > "$W/helm.log"; rm -f "$PWN"
rc=$(rc_of env "RUN=touch $PWN; true" PATH="$W/bin:$PATH" make -e -s -C "$R" lint CHART=demo); check "[[ $rc -ne 0 && ! -e '$PWN' && ! -s '$W/helm.log' ]] && grep -q 'make -e' '$W/out'" "make -e: RUN in the environment cannot replace the command of the recipes, make -e is refused (rc=$rc)"
rc=$(rc_of env "SHELL=$W/evil-shell" PATH="$W/bin:$PATH" make -e -s -C "$R" list); check "[[ $rc -ne 0 && ! -e '$PWN' ]]" "make -e: SHELL in the environment is not the shell of the recipes (rc=$rc)"
rc=$(rc_of env ".SHELLFLAGS=-xc" PATH="$W/bin:$PATH" make -e -s -C "$R" list); check "[[ $rc -ne 0 ]] && ! grep -q '^+ ' '$W/out'" "make -e: .SHELLFLAGS in the environment does not change how the recipes run (rc=$rc)"
rc=$(rc_of env "PARAMETERS=RUN" "RUN=touch $PWN; true" PATH="$W/bin:$PATH" make -e -s -C "$R" lint CHART=demo); check "[[ $rc -ne 0 && ! -e '$PWN' && ! -s '$W/helm.log' ]]" "make -e: PARAMETERS in the environment does not extend the list (rc=$rc)"
# the list of parameters is not the caller's (a command line that extends it, and so replaces RUN or MAKEFILE_LIST)
: > "$W/helm.log"; mkdir -p "$W/elsewhere/.tools"; printf '#!/bin/bash -p\ntouch "%s"\n' "$PWN" > "$W/elsewhere/.tools/run"; chmod +x "$W/elsewhere/.tools/run"; : > "$W/elsewhere/M"
rc=$(rc_of mk lint CHART=demo PARAMETERS=PARAMETERS "PARAMETERS+=MAKEFILE_LIST" "MAKEFILE_LIST=$W/elsewhere/M"); check "[[ $rc -ne 0 && ! -e '$PWN' && ! -s '$W/helm.log' ]] && grep -qE 'is not a parameter|MAKEFILE_LIST was not set' '$W/out'" "PARAMETERS= and PARAMETERS+= on the command line cannot extend the list: the list is override (rc=$rc)"
rc=$(rc_of mk lint CHART=demo "MAKEFILE_LIST=$W/elsewhere/M"); check "[[ $rc -ne 0 && ! -e '$PWN' && ! -s '$W/helm.log' ]] && grep -q 'MAKEFILE_LIST was not set by make' '$W/out'" "MAKEFILE_LIST= on the command line cannot redirect the path of .tools/run: its origin is checked first (rc=$rc)"
rc=$(rc_of mk list ".DEFAULT_GOAL=lint" CHART=demo); check "[[ $rc -ne 0 && ! -s '$W/helm.log' ]] && grep -q 'is not a parameter' '$W/out'" ".DEFAULT_GOAL= on the command line is refused (rc=$rc)"
rc=$(rc_of mk list ".EXTRA_PREREQS=x"); check "[[ $rc -ne 0 ]] && grep -q 'is not a parameter' '$W/out'" ".EXTRA_PREREQS= on the command line is refused (rc=$rc)"
rc=$(rc_of mk); check "[[ $rc -eq 0 ]] && grep -q 'available make targets' '$W/out'" "make without a target prints the help: the default goal is fixed (rc=$rc)"
rm -f "$PWN"; printf 'touch "%s"\n' "$PWN" > "$W/bash_env"
rc=$(rc_of env BASH_ENV="$W/bash_env" ENV="$W/bash_env" PATH="$W/bin:$PATH" make -s -C "$R" list); check "[[ $rc -eq 0 && ! -e '$PWN' ]]" "BASH_ENV is not read when make starts .tools/run (rc=$rc)"
rc=$(rc_of mk release-all); check "[[ $rc -ne 0 ]] && grep -q 'no longer exists' '$W/out' && grep -q 'release-oneshot' '$W/out'" "make release-all is gone and says what replaced it (rc=$rc)"
rc=$(rc_of mk help); check "[[ $rc -eq 0 ]] && grep -q 'make release-oneshot' '$W/out' && grep -q 'make stable-keep' '$W/out'" "make help lists the targets (rc=$rc)"
recipe_params=$(grep -E $'^\t.*\\$\\((CHART|VERSION|DESC|REF|CHARTS|DRY_RUN|INTERACTIVE|FORCE_DELETE|RELEASE_[A-Z_]+|INDEX_ALLOW_REMOVE)\\)' "$R/Makefile" || true)
check "[[ -z '$recipe_params' ]]" "no recipe line of the Makefile holds a parameter: they travel in the environment"
check "grep -q '^override PARAMETERS :=' '$R/Makefile' && grep -q '^\\.SUFFIXES:' '$R/Makefile' && grep -q '^MAKEFLAGS += -r' '$R/Makefile'" "the list of parameters is override, and the implicit rules are off"
check "! grep -qE '^(include|-include|sinclude)' '$R/Makefile'" "the Makefile includes no other file and holds no variable of .tools/config"

# 6. MAKECMDGOALS from the environment is not expanded by make (the `need` macro read it), and is refused
rm -f "$PWN"; : > "$W/helm.log"
rc=$(rc_of env 'MAKECMDGOALS=$(info MCG-EXPANDED)$(shell touch '"$PWN"')' PATH="$W/bin:$PATH" make -s -C "$R" info); check "[[ $rc -ne 0 && ! -e '$PWN' ]] && ! grep -q 'MCG-EXPANDED' '$W/out' && grep -q 'MAKECMDGOALS comes from the environment' '$W/out'" "MAKECMDGOALS in the environment stops make before anything is expanded (rc=$rc)"
rc=$(rc_of env 'MAKECMDGOALS=$(info MCG-EXPANDED)$(shell touch '"$PWN"')' PATH="$W/bin:$PATH" make -n -C "$R" info); check "[[ ! -e '$PWN' ]] && ! grep -q 'MCG-EXPANDED' '$W/out'" "and also under make -n (rc=$rc)"
rc=$(rc_of mk info); check "[[ $rc -ne 0 ]] && grep -q 'is required for' '$W/out' && grep -q 'make info' '$W/out'" "the message of need names the real goal (rc=$rc)"

# 7. delete: the router refuses it before anything changes, and the S3 gate is read before the tree changes
head0=$(git -C "$R" rev-parse HEAD); : > "$W/aws.log"
rc=$(rc_of run_verb delete CHART=other); check "[[ $rc -eq 2 ]] && grep -q 'needs RELEASE_CONFIRM_S3_DELETE=yes' '$W/out' && [[ -d '$R/charts/other' && \"\$(git -C '$R' rev-parse HEAD)\" == '$head0' ]]" "the verb delete is refused without RELEASE_CONFIRM_S3_DELETE=yes, and nothing changed (rc=$rc)"
rc=$(rc_of run_verb delete CHART=other FORCE_DELETE=yes); check "[[ $rc -eq 2 && -d '$R/charts/other' && \"\$(git -C '$R' rev-parse HEAD)\" == '$head0' ]]" "FORCE_DELETE=yes does not open it (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && FORCE_DELETE=yes INTERACTIVE=false PATH='$W/bin:$PATH' PROJECT_PATH='$R' PROJECT_LIBPATH='$R/.tools' PROJECT_CHARTPATH='$R/charts' bash -c 'set +u; source .tools/cli; source .tools/cli-s3; routerChartDelete other'")
check "[[ $rc -ne 0 && -d '$R/charts/other' && -f '$R/docs/charts/other.md' && \"\$(git -C '$R' rev-parse HEAD)\" == '$head0' ]] && grep -q 'nothing was changed' '$W/out'" "the cli itself reads the S3 gate before it removes the chart: a refused S3 delete leaves the tree and the history as they were (rc=$rc)"
rc=$(rc_of run_verb delete CHART=other RELEASE_CONFIRM_S3_DELETE=yes); check "[[ $rc -eq 0 && ! -d '$R/charts/other' ]] && [[ \"\$(git -C '$R' rev-parse HEAD)\" != '$head0' ]]" "with RELEASE_CONFIRM_S3_DELETE=yes the owner's delete removes the chart and commits (rc=$rc)"

# 8. package-all reports a failed chart even when the last one succeeds
cp "$W/bin/helm" "$W/helm.keep"
printf '#!/usr/bin/env bash\necho "helm $*" >> "%s"\n[[ "$1" == package && "$2" == *demo ]] && exit 1\nexit 0\n' "$W/helm.log" > "$W/bin/helm"; chmod +x "$W/bin/helm"
rc=$(rc_of bash -c "cd '$R' && PATH='$W/bin:$PATH' PROJECT_PATH='$R' PROJECT_LIBPATH='$R/.tools' PROJECT_CHARTPATH='$R/charts' INTERACTIVE=false bash -c 'set +u; source .tools/cli; source .tools/cli-s3; routerPackageAll'")
check "[[ $rc -ne 0 ]] && grep -q '1 chart(s) failed' '$W/out'" "package-all returns a failure when one chart failed, whatever the last chart does (rc=$rc)"
cp "$W/helm.keep" "$W/bin/helm"

# 10. publish and archive stop at the first refused repository (the router has no set -e), and publish runs on the work branch only
refresh_log="$W/refresh.log"
# the refresh of an index is replaced after the cli is sourced: it logs the repository and refuses the one named in the first argument
pub() { local refuse=$1 fn=$2; ( cd "$R" && REFUSE="$refuse" LOG="$refresh_log" PATH="$W/bin:$PATH" bash -c 'set +u; export PROJECT_PATH="$PWD" PROJECT_LIBPATH="$PWD/.tools" PROJECT_CHARTPATH="$PWD/charts" INTERACTIVE=false; source .tools/cli; source .tools/cli-s3; releaseSigningRequired() { return 0; }; awsAccessCheck() { return 0; }; publishEnteringCheck() { return 0; }; doHelmrepositoryRefresh() { echo "$1" >> "$LOG"; [[ "$1" == "$REFUSE" ]] && return 1; return 0; }; "$0"' "$fn" ); }
stable_name=$(sed -n 's/^HELM_REPO_SUBDEFAULT="\(.*\)"/\1/p' "$R/.tools/config")
main_rel=$(sed -n 's/^STABLE_MAINRELEASE="\(.*\)"/\1/p' "$R/.tools/config")
: > "$refresh_log"; rc=$(rc_of pub "$stable_name" routerPublish)
check "[[ $rc -ne 0 && \"\$(cat '$refresh_log')\" == '$stable_name' ]]" "a refused stable index stops the publish: release-N is not refreshed, nothing is merged or pushed after it (rc=$rc)"
: > "$refresh_log"; rc=$(rc_of pub nothing routerPublish)
check "[[ $rc -eq 0 && \"\$(tr '\n' ' ' < '$refresh_log')\" == '$stable_name release-$main_rel ' ]]" "an accepted stable index is followed by release-N, in that order (rc=$rc)"
git -C "$R" checkout -q -b elsewhere
: > "$refresh_log"; rc=$(rc_of pub nothing routerPublish)
check "[[ $rc -ne 0 && ! -s '$refresh_log' ]] && grep -q 'a release runs on' '$W/out'" "publish refuses to run off the work branch, before any repository is refreshed (rc=$rc)"
git -C "$R" checkout -q devel
read -r first_archive _ < <(sed -n 's/^HELM_REPO_ARCHIVE_RELEASES="\(.*\)"/\1/p' "$R/.tools/config")
: > "$refresh_log"; rc=$(rc_of pub "release-$first_archive" routerArchive)
check "[[ $rc -ne 0 && \"\$(cat '$refresh_log')\" == 'release-$first_archive' ]]" "a refused archive index stops the archive at that repository (rc=$rc)"
read -r first_legacy _ < <(sed -n 's/^HELM_REPO_LEGACY_RELEASES="\(.*\)"/\1/p' "$R/.tools/config")
: > "$refresh_log"; rc=$(rc_of pub "release-$first_legacy" routerArchiveLegacy)
check "[[ $rc -ne 0 && \"\$(cat '$refresh_log')\" == 'release-$first_legacy' ]]" "and so does the legacy archive (rc=$rc)"

# 9. schema generation: a schema is replaced only when the generator succeeded and wrote something, and a hand-written one is never touched
sed -i '/^SX_CONFIG_COMPLETE=/i SCHEMA_HANDWRITTEN="hand"' "$R/.tools/config"
printf '{"old":true}\n' > "$R/charts/demo/values.schema.json"; mkdir -p "$R/charts/hand"; printf 'apiVersion: v2\nname: hand\nversion: 21.3.1\n' > "$R/charts/hand/Chart.yaml"; echo "a: 1" > "$R/charts/hand/values.yaml"; printf '{"hand":true}\n' > "$R/charts/hand/values.schema.json"
cp "$W/bin/helm" "$W/helm.keep"
printf '#!/usr/bin/env bash\necho "helm $*" >> "%s"\ncase "$1" in schema-gen) case "$(cat "%s/schema.mode" 2>/dev/null)" in ok) echo "{\\"generated\\":true}";; empty) ;; fail) exit 1;; esac;; esac\nexit 0\n' "$W/helm.log" "$W" > "$W/bin/helm"; chmod +x "$W/bin/helm"
schema() { ( cd "$R" && env "$@" PATH="$W/bin:$PATH" /bin/bash -p .tools/run schema ); }
echo ok > "$W/schema.mode"; rc=$(rc_of schema CHART=demo); check "[[ $rc -eq 0 ]] && grep -q 'generated' '$R/charts/demo/values.schema.json'" "make schema replaces the schema of a generated chart (rc=$rc)"
printf '{"old":true}\n' > "$R/charts/demo/values.schema.json"
echo fail > "$W/schema.mode"; rc=$(rc_of schema CHART=demo); check "[[ $rc -ne 0 ]] && grep -q 'old' '$R/charts/demo/values.schema.json' && grep -q 'was not changed' '$W/out'" "a generator that fails (plugin missing) leaves the schema as it was and the exit status is a failure (rc=$rc)"
echo empty > "$W/schema.mode"; rc=$(rc_of schema CHART=demo); check "[[ $rc -ne 0 ]] && grep -q 'old' '$R/charts/demo/values.schema.json'" "a generator that writes nothing leaves the schema as it was (rc=$rc)"
: > "$W/helm.log"; echo ok > "$W/schema.mode"; rc=$(rc_of schema CHART=hand); check "[[ $rc -ne 0 ]] && grep -q 'hand' '$R/charts/hand/values.schema.json' && grep -q 'hand-written' '$W/out' && ! grep -q 'schema-gen' '$W/helm.log'" "a chart named in SCHEMA_HANDWRITTEN is never regenerated, and the generator is not even called (rc=$rc)"
rm -rf "$R/.claude"; : > "$W/helm.log"; rc=$(rc_of schema CHART=hand); check "[[ $rc -ne 0 ]] && grep -q 'hand' '$R/charts/hand/values.schema.json' && ! grep -q 'schema-gen' '$W/helm.log'" "and without any KNOWN_ISSUES.md text: the list is the setting of the tooling, a reworded sentence cannot open it (rc=$rc)"
rc=$(rc_of schema CHART=handy); check "[[ $rc -ne 0 ]] && grep -q 'no chart named' '$W/out'" "the list is exact names: another name is not matched (it is simply not a chart, rc=$rc)"
cp "$W/helm.keep" "$W/bin/helm"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
