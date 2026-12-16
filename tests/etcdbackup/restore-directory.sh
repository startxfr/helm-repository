#!/usr/bin/env bash
# Tests (helm only, no cluster, no network) of etcdRestore.directory of cluster-etcdbackup: the restore pod is privileged and runs chmod 700 on this host
# directory, so the template and the schema accept a directory below /home/core only (no /etc, /usr, /var/lib, no .. segment, not /home/core itself).
# Needs the subchart of the chart (helm dependency build charts/cluster-etcdbackup) and helm 3.14 or newer.
# Usage: tests/etcdbackup/restore-directory.sh
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CHART=$ROOT/charts/cluster-etcdbackup
if ! command -v helm >/dev/null 2>&1; then
  [[ -n "${CI:-}" ]] && { echo "FAIL helm is not installed (CI is set)"; exit 1; }
  echo "skip: helm is not installed"; exit 0
fi
ls "$CHART/charts/"project-*.tgz >/dev/null 2>&1 || { echo "FAIL the subchart of charts/cluster-etcdbackup is missing: run helm dependency build charts/cluster-etcdbackup"; exit 1; }
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL $1"; }
render() { helm template x "$CHART" --set etcdRestore.enabled=true --set-string "etcdRestore.directory=$1" 2>&1; }
for d in /home/core/assets/etcd-restore /home/core/restore /home/core/a/b.c/d_e-f /home/core/assets/etcd-restore/; do
  out=$(render "$d"); rc=$?
  if [[ $rc -eq 0 && "$out" == *"kind: CronJob"* ]]; then ok "accepted: $d"; else bad "refused but valid: $d (rc=$rc)"; fi
done
for d in /etc/kubernetes /usr/local /var/lib/etcd /home/core /home/core/ /home/core/../etc /home/core/a/.. /home/coreos/x /var/home/core/x /root /home/core/a\ b '/home/core/a;b' 'home/core/x' ''; do
  [[ -z "$d" ]] && continue
  out=$(render "$d"); rc=$?
  if [[ $rc -ne 0 && ( "$out" == *"etcdRestore.directory"* || "$out" == *"directory"* ) ]]; then ok "refused: $d"; else bad "accepted or refused for another reason: $d (rc=$rc: ${out:0:120})"; fi
done
# the schema alone: the pattern is the same prefix (the template check is bypassed when the restore is disabled, the schema still runs)
out=$(helm template x "$CHART" --set-string "etcdRestore.directory=/etc/kubernetes" 2>&1); rc=$?
if [[ $rc -ne 0 && "$out" == *"pattern"* ]]; then ok "schema: /etc/kubernetes is refused even with etcdRestore.enabled false"; else bad "schema accepts /etc/kubernetes (rc=$rc: ${out:0:120})"; fi
echo "summary: $PASS passed, $FAIL failed"
exit $((FAIL > 0))
