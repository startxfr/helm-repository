#!/usr/bin/env bash
# Test (bash, no network, no cluster, no AWS) of .tools/sandbox: a command run through it finds no cluster configuration and no AWS credential,
# whatever the environment of the workstation, and its exit code is kept. A fake oc and a fake kubectl record what they see; the refused commands (make, sx-helm, gpg, aws, git push...) are faked too and must never run.
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SB=$ROOT/.tools/sandbox
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }

[[ -x $SB ]] || { echo "FAIL .tools/sandbox is not executable"; exit 1; }
mkdir -p "$W/bin"
for t in oc kubectl; do
cat > "$W/bin/$t" <<S
#!/usr/bin/env bash
echo "$t KUBECONFIG=\${KUBECONFIG-unset} AWS_PROFILE=\${AWS_PROFILE-unset} AWS_ACCESS_KEY_ID=\${AWS_ACCESS_KEY_ID-unset} AWS_CONFIG_FILE=\${AWS_CONFIG_FILE-unset} KUBERNETES_SERVICE_HOST=\${KUBERNETES_SERVICE_HOST-unset} HELM_KUBECONTEXT=\${HELM_KUBECONTEXT-unset}" >> "$W/seen.log"
S
chmod 755 "$W/bin/$t"
done
: > "$W/seen.log"
# a workstation environment full of credentials and cluster addresses
export AWS_PROFILE=prod AWS_ACCESS_KEY_ID=AKIAEXAMPLE AWS_SECRET_ACCESS_KEY=secret AWS_SESSION_TOKEN=tok KUBECONFIG=$W/real-kubeconfig KUBERNETES_SERVICE_HOST=10.0.0.1 \
       HELM_KUBECONTEXT=prod-cluster HELM_KUBEAPISERVER=https://api.example.com OPENSHIFT_BUILD_NAME=b AZURE_CLIENT_ID=a GOOGLE_APPLICATION_CREDENTIALS=/x GCP_PROJECT=p
ENVOUT=$(PATH=$W/bin:$PATH "$SB" env 2>&1)
check '[[ $(grep -c "^KUBECONFIG=/dev/null$" <<<"$ENVOUT") -eq 1 ]]' 'KUBECONFIG is /dev/null'
check '[[ $(grep -c "^AWS_CONFIG_FILE=/dev/null$" <<<"$ENVOUT") -eq 1 && $(grep -c "^AWS_SHARED_CREDENTIALS_FILE=/dev/null$" <<<"$ENVOUT") -eq 1 ]]' 'the AWS configuration and credentials files are /dev/null'
check '[[ $(grep -c "^AWS_EC2_METADATA_DISABLED=true$" <<<"$ENVOUT") -eq 1 ]]' 'the instance metadata service is disabled'
check '! grep -qE "^(AWS_PROFILE|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY|AWS_SESSION_TOKEN|KUBERNETES_SERVICE_HOST|HELM_KUBECONTEXT|HELM_KUBEAPISERVER|OPENSHIFT_BUILD_NAME|AZURE_CLIENT_ID|GOOGLE_APPLICATION_CREDENTIALS|GCP_PROJECT)=" <<<"$ENVOUT"' 'no credential and no cluster address of the workstation is left'
check '! grep -q "real-kubeconfig" <<<"$ENVOUT"' 'the KUBECONFIG of the workstation is not kept'
PATH=$W/bin:$PATH "$SB" oc get pods; PATH=$W/bin:$PATH "$SB" kubectl get nodes
check 'grep -q "^oc KUBECONFIG=/dev/null AWS_PROFILE=unset AWS_ACCESS_KEY_ID=unset AWS_CONFIG_FILE=/dev/null KUBERNETES_SERVICE_HOST=unset HELM_KUBECONTEXT=unset$" "$W/seen.log"' 'oc finds no cluster configuration through the sandbox'
check 'grep -q "^kubectl KUBECONFIG=/dev/null AWS_PROFILE=unset AWS_ACCESS_KEY_ID=unset AWS_CONFIG_FILE=/dev/null " "$W/seen.log"' 'kubectl finds no profile, no key and no kubeconfig through the sandbox'
check '[[ $(AWS_PROFILE=x PATH=$W/bin:$PATH kubectl get nodes; grep -c "AWS_PROFILE=x" "$W/seen.log") -eq 1 ]]' 'control: without the sandbox the fake kubectl does see the profile'
"$SB" bash -c 'exit 3'; rc=$?
check '[[ $rc -eq 3 ]]' 'the exit code of the command is kept (3)'
"$SB" true; check '[[ $? -eq 0 ]]' 'a successful command exits 0'
"$SB" 2>/dev/null; check '[[ $? -eq 2 ]]' 'no command is a usage error (exit 2)'
# the refusal list: the commands that release, sign, publish or change a remote are not run through the sandbox (exit 3, nothing executed)
: > "$W/ran.log"
for t in make sx-helm gpg gpg2 aws git helm env sudo; do
cat > "$W/bin/$t" <<S
#!/usr/bin/env bash
echo "$t \$*" >> "$W/ran.log"
S
chmod 755 "$W/bin/$t"
done
refused() { local rc; PATH=$W/bin:$PATH "$SB" "$@" >/dev/null 2>&1; rc=$?; [[ $rc -eq 3 ]]; }
allowed() { PATH=$W/bin:$PATH "$SB" "$@" >/dev/null 2>&1; }
check 'refused make publish && refused make' 'make is refused, any target'
check 'refused sx-helm x' 'sx-helm is refused'
check 'refused gpg --sign f && refused gpg2 --version' 'gpg and gpg2 are refused'
check 'refused aws s3 ls' 'aws is refused'
check 'refused git push origin devel && refused git -C /tmp push && refused git tag v1 && refused git merge x && refused git config a b' 'git push, tag, merge and config are refused (also after -C)'
check 'refused git --git-dir .git push --dry-run && refused git --work-tree /tmp push && refused git -C /tmp --no-pager tag' 'git push or tag after a global option that takes a value is refused'
check 'refused helm -n x push --help && refused helm --namespace x push --help && refused helm --kube-context c plugin list' 'helm push or plugin after a global option that takes a value is refused'
check 'refused git -c core.sshCommand=x status && refused git --exec-path=/x status && refused git --config-env=a=B status' 'git -c, --config-env and --exec-path are refused'
check 'refused helm push c o && refused helm plugin list && refused helm template --post-renderer x t .' 'helm push, plugin and --post-renderer are refused'
check 'refused env FOO=1 make publish && refused sudo aws s3 ls' 'env and sudo that carry a refused command are refused'
check 'refused bash -c "true; make publish" && refused sh -c "git push" && refused bash -c "echo x | aws s3 rm y"' 'bash -c and sh -c that carry a refused command are refused'
check '[[ ! -s $W/ran.log ]]' 'none of the refused commands was executed'
check 'allowed git status && allowed git log -1 && allowed env FOO=1 true && allowed bash -c "echo hello" && allowed oc get pods' 'git status, log, env, bash -c and oc stay allowed'
cp "$SB" "$W/sandbox.bak"; sed -i 's/make|sx-helm|gpg|gpg2|aws) refuse/XXXX) refuse/' "$SB"
check '! refused make publish' 'mutation: without the make line of the refusal list make is not refused (the check above would fail)'
cp "$W/sandbox.bak" "$SB"
if command -v helm >/dev/null 2>&1; then
  "$SB" helm template t "$ROOT/charts/project" >/dev/null 2>&1; check '[[ $? -eq 0 ]]' 'helm template of a chart still works through the sandbox (no cluster needed)'
fi
echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
