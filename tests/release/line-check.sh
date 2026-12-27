#!/usr/bin/env bash
# Tests (real git in a throw-away repository, fake gh and glab that answer from files, no network, no credential) of `make line-check LINE=N`:
# the read-only check of devel-N, master-N and stable-N (ADR-0014): the tooling of the branches against devel, and the protection that GitHub and
# GitLab apply to the names, which must be confirmed BEFORE the first push of a maintenance branch. It writes nothing, uses GET only, fails closed
# (NOT VERIFIED and a non-zero exit when the rules cannot be read) and prints no secret. Usage: tests/release/line-check.sh
set -uo pipefail
export LC_ALL=C
source "$(dirname "${BASH_SOURCE[0]}")/fixture.sh"
trap 'rm -rf "$W"' EXIT
command -v make >/dev/null 2>&1 || { echo "FAIL make is not installed"; exit 1; }
mkrepo
cp "$ROOT/.tools/run" "$W/repo/.tools/run"; chmod 755 "$W/repo/.tools/run"
cp "$ROOT/.tools/line-check.py" "$W/repo/.tools/line-check.py"
cp "$ROOT/Makefile" "$W/repo/Makefile"
G add -A; G commit -q -m "router and line-check"
G remote add origin git@github.com:acme/helm-repository.git
G remote add gitlab git@gitlab.com:acme/group/helm.git
for r in origin gitlab; do "$REALGIT" init -q --bare "$W/remote-$r"; done
G config "url.$W/remote-origin.insteadOf" git@github.com:acme/helm-repository.git
G config "url.$W/remote-gitlab.insteadOf" git@gitlab.com:acme/group/helm.git
R="$W/repo"; SECRET="ghp""_FAKE0123456789SECRETTOKEN"   # built from two parts: a fake value for the leak test, never a real token

# the line branches: cut from devel, each with its own line variables in .tools/config
cut() {
  G switch -q -c "$1" devel
  sed -i 's/^WORK_BRANCH=.*/WORK_BRANCH="devel-21"/; s/^MASTER_BRANCH=.*/MASTER_BRANCH="master-21"/; s/^STABLE_BRANCH=.*/STABLE_BRANCH="stable-21"/' "$R/.tools/config"
  G commit -q -am "line 21 maintenance: the line variables of .tools/config"
  G switch -q devel
}
for b in devel-21 master-21 stable-21; do cut $b; done

# fake gh and glab: they log their arguments and answer from files (the router rebuilds the environment: no variable reaches them)
cat > "$W/bin/gh" <<S
#!/usr/bin/env bash
[[ "\$1" == --version ]] && { echo "gh version 2.0.0 (fake)"; exit 0; }
echo "gh \$*" >> "$W/api.log"
mode=\$(cat "$W/gh.mode" 2>/dev/null || echo ok); path=\${@: -1}; branch=\${path##*/}; kind=\${branch%%-*}
if [[ "\$path" == */rulesets/* && "\$mode" == ok ]]; then
  [[ -e "$W/gh.ruleset.fail" ]] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  cat "$W/gh.ruleset"; exit 0
fi
case "\$mode" in
  ok)      types=\$(cat "$W/gh.rules.\$kind" 2>/dev/null || echo "deletion non_fast_forward update"); out=""; for t in \$types; do out+="{\"type\":\"\$t\",\"ruleset_id\":7,\"ruleset_source_type\":\"Repository\",\"ruleset_source\":\"acme/helm-repository\"},"; done; echo "[\${out%,}]";;
  http403) echo "gh: Forbidden (HTTP 403) token $SECRET" >&2; exit 1;;
  http404) echo "gh: Not Found (HTTP 404)" >&2; exit 1;;
  nologin) echo "gh: authentication required, token $SECRET" >&2; exit 4;;
  garbage) echo "<html>not json $SECRET</html>";;
  object)  echo '{"message":"x"}';;
  numtype) echo '[{"type":5}]';;
  many)    out=""; for i in \$(seq 1 100); do out+="{\"type\":\"deletion\",\"ruleset_id\":7},"; done; echo "[\${out%,}]";;
  failjson) echo '[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"update"}]'; echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1;;
esac
S
cat > "$W/bin/glab" <<S
#!/usr/bin/env bash
[[ "\$1" == --version ]] && { echo "glab version 1.0.0 (fake)"; exit 0; }
echo "glab \$*" >> "$W/api.log"
mode=\$(cat "$W/glab.mode" 2>/dev/null || echo ok); page=\${@: -1}; page=\${page##*page=}
case "\$mode" in
  ok)      if [[ "\$page" == 1 ]]; then cat "$W/glab.json"; elif [[ "\$page" == 2 && -e "$W/glab2.json" ]]; then cat "$W/glab2.json"; else echo '[]'; fi;;
  endless) cat "$W/glab.json";;
  http401) echo "glab: 401 Unauthorized (HTTP 401) $SECRET" >&2; exit 1;;
  garbage) echo "not json $SECRET";;
esac
S
chmod +x "$W/bin/gh" "$W/bin/glab"
pattern() {   # pattern NAME FORCE LEVELS...: one protected branch entry (the same levels may push and merge)
  local name=$1 force=$2 levels="" l; shift 2
  for l in "$@"; do levels+="{\"access_level\":$l},"; done
  printf '{"name":"%s","allow_force_push":%s,"push_access_levels":[%s],"merge_access_levels":[%s],"unprotect_access_levels":[{"access_level":40}]}' "$name" "$force" "${levels%,}" "${levels%,}"
}
good_glab() { printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"; }
good_glab; echo ok > "$W/gh.mode"; echo ok > "$W/glab.mode"
ruleset() { printf '{"id":7,"enforcement":"%s","bypass_actors":[%s]}' "$1" "$2" > "$W/gh.ruleset"; }
ADMIN='{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}'
ruleset active "$ADMIN"
lc() { ( cd "$R" && env PATH="$W/bin:$PATH" python3 -I .tools/line-check.py "$@" ); }
rc_of() { "$@" > "$W/out" 2>&1; echo $?; }
fingerprint() { find "$R" -type f -printf '%p %s %T@\n' | sort | md5sum; }

# 1. everything is as it must be
before=$(fingerprint); : > "$W/api.log"
rc=$(rc_of lc 21)
check "[[ $rc -eq 0 ]] && grep -q '^OK: ' '$W/out' && [[ \$(grep -c 'PROTECTED (' '$W/out') -eq 6 ]] && ! grep -q 'NOT PROTECTED:\\|NOT VERIFIED' '$W/out'" "tooling, GitHub and GitLab all as required: OK, six PROTECTED lines (rc=$rc)"
check "[[ \$(grep -c 'same tooling as devel' '$W/out') -eq 3 && \$(grep -c 'describes line 21' '$W/out') -eq 3 ]]" "the three branches carry the tooling of devel and a .tools/config that describes line 21"
check "[[ \"\$(fingerprint)\" == \"$before\" ]]" "nothing was written in the repository (files, sizes and times, .git included)"
check "[[ \$(grep -c '^gh ' '$W/api.log') -eq 4 && \$(grep -c '^glab ' '$W/api.log') -eq 2 ]] && ! grep -qE ' (-X|--method|-f|-F|--field|--raw-field|--input|-i|--include|--hostname)( |\$)' '$W/api.log' && ! grep -qE '(POST|PUT|PATCH|DELETE)' '$W/api.log'" "the API calls are 4 reads of GitHub (the three names and the ruleset, read once) and 2 of GitLab (a page, then the empty one), with no method, no field and no input"
check "grep -q '^gh api -H Accept: application/vnd.github+json repos/acme/helm-repository/rules/branches/devel-21?per_page=100\$' '$W/api.log' && grep -q '^gh api -H Accept: application/vnd.github+json repos/acme/helm-repository/rulesets/7\$' '$W/api.log' && grep -q '^glab api projects/acme%2Fgroup%2Fhelm/protected_branches?per_page=100&page=1\$' '$W/api.log'" "the paths are the rules that apply to the branch name, their ruleset, and the protected branches of the project"

# 2. a branch that does not exist yet is not a problem: that is the state before it is cut, the protection is what matters
G branch -q -D devel-21 master-21 stable-21 >/dev/null 2>&1; G branch -D devel-21 master-21 stable-21 >/dev/null 2>&1
rc=$(rc_of lc 21)
check "[[ $rc -eq 0 && \$(grep -c 'ABSENT' '$W/out') -eq 3 ]] && grep -q '^OK: ' '$W/out'" "before the branches are cut: ABSENT three times, the protection is checked on the names, OK (rc=$rc)"
for b in devel-21 master-21 stable-21; do cut $b; done

# 3. the protection is missing on GitHub: a definite problem
echo "deletion" > "$W/gh.rules.master"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: no enforced rule non_fast_forward, update' '$W/out' && ! grep -q '^OK' '$W/out'" "a master-N that GitHub lets rewrite is NOT PROTECTED and the exit status is 1 (rc=$rc)"
echo "" > "$W/gh.rules.stable"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'stable-21 *NOT PROTECTED: no enforced rule deletion, non_fast_forward, update (rules enforced: none; bypass: nobody)' '$W/out'" "no rule at all is NOT PROTECTED, not 'protected by default' (rc=$rc)"
rm -f "$W/gh.rules.master" "$W/gh.rules.stable"
echo "deletion non_fast_forward" > "$W/gh.rules.devel"
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && grep -q 'devel-21 *PROTECTED (rules enforced: deletion, non_fast_forward; bypass: admin role only' '$W/out'" "devel-N needs no restriction of updates (rc=$rc)"; rm -f "$W/gh.rules.devel"

# 3b. the rulesets that the rules come from: enforcement and bypass
ruleset evaluate "$ADMIN"; rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: no enforced rule deletion, non_fast_forward, update (rules enforced: none; not enforced: deletion (evaluate)' '$W/out' && ! grep -q '^OK' '$W/out'" "a ruleset in 'evaluate' mode does not protect: its rules are listed as not enforced (rc=$rc)"
ruleset disabled "$ADMIN"; rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'not enforced: .*(disabled)' '$W/out'" "a disabled ruleset does not protect (rc=$rc)"
ruleset active "$ADMIN"',{"actor_id":12,"actor_type":"Team","bypass_mode":"always"}'; rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: the rules can be bypassed by more than the admin role (.*bypass: Team)' '$W/out' && grep -q 'devel-21 *NOT PROTECTED: the rules can be bypassed by more than the admin role (.*bypass: Team)' '$W/out'" "a team that can bypass the rules makes the three names NOT PROTECTED (rc=$rc)"
ruleset active '{"actor_id":1,"actor_type":"OrganizationAdmin","bypass_mode":"always"}'; rc=$(rc_of lc 21)
check "[[ $rc -eq 0 ]] && grep -q 'master-21 *PROTECTED (.*bypass: admin role only' '$W/out'" "the organization admin role is an admin bypass (rc=$rc)"
printf '{"id":7,"enforcement":"active"}' > "$W/gh.ruleset"; rc=$(rc_of lc 21)
check "[[ $rc -eq 3 ]] && grep -q 'bypass actors of ruleset 7 are not visible' '$W/out' && ! grep -q 'PROTECTED (rules enforced' '$W/out'" "a ruleset whose bypass actors are not visible: NOT VERIFIED, not PROTECTED (rc=$rc)"
printf '{"id":7,"bypass_actors":[]}' > "$W/gh.ruleset"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'unknown shape' '$W/out'" "a ruleset without enforcement is NOT VERIFIED (rc=$rc)"
printf 'not json' > "$W/gh.ruleset"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'unknown shape' '$W/out'" "a ruleset that is not JSON is NOT VERIFIED (rc=$rc)"
ruleset active "$ADMIN"; : > "$W/gh.ruleset.fail"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'HTTP 404' '$W/out' && ! grep -q 'PROTECTED (rules enforced' '$W/out'" "a ruleset that cannot be read (404) is NOT VERIFIED (rc=$rc)"; rm -f "$W/gh.ruleset.fail"
ruleset active "$ADMIN"

# 4. GitLab
printf '[%s]' "$(pattern 'master' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && [[ \$(grep -c 'gitlab\\|NOT PROTECTED: no protected branch pattern' '$W/out') -ge 1 ]] && grep -q 'master-21 *NOT PROTECTED: no protected branch pattern matches it' '$W/out'" "the pattern 'master' does not protect master-21: only a matching pattern counts (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 30 40)" "$(pattern 'stable-*' true 40)" > "$W/glab.json"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: level 30 may push' '$W/out' && grep -q 'stable-21 *NOT PROTECTED: a force push is allowed' '$W/out'" "developers allowed to push, or a force push allowed, are NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 0)" "$(pattern 'stable-2*' false 30)" > "$W/glab.json"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'stable-21 *NOT PROTECTED: level 30 may push' '$W/out'" "when two patterns match, the most permissive one is what applies (rc=$rc)"
printf '[%s,%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' true 40)" "$(pattern 'stable-2*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && grep -q 'stable-21 *NOT PROTECTED: a force push is allowed' '$W/out'" "when two patterns match and one allows a force push, the force push is allowed (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'master-21 *NOT VERIFIED (the answer has an unknown shape, or no push, merge or unprotect level)' '$W/out'" "a protected branch with no push level at all is NOT VERIFIED (rc=$rc)"
printf '[%s,{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40},{"access_level":40,"user_id":9}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40}]},%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: a user may push' '$W/out'" "a named user allowed to push to master-N is NOT PROTECTED (rc=$rc)"
good_glab

# 5. fail closed: nothing can be read
for mode in http403 http404 nologin garbage object numtype failjson; do
  echo "$mode" > "$W/gh.mode"; rc=$(rc_of lc 21)
  check "[[ $rc -eq 3 ]] && grep -q 'NOT VERIFIED' '$W/out' && ! grep -q 'PROTECTED (rules' '$W/out' && ! grep -q 'PROTECTED (rules enforced' '$W/out' && ! grep -q '^OK' '$W/out'" "GitHub answering '$mode': NOT VERIFIED, exit 3, never PROTECTED (rc=$rc)"
  check "! grep -q '$SECRET' '$W/out' && ! grep -qi 'token' '$W/out'" "and no token or raw answer is printed ('$mode')"
done
echo ok > "$W/gh.mode"
for mode in http401 garbage; do
  echo "$mode" > "$W/glab.mode"; rc=$(rc_of lc 21)
  check "[[ $rc -eq 3 ]] && grep -q 'NOT VERIFIED' '$W/out' && ! grep -q '$SECRET' '$W/out' && ! grep -q '^OK' '$W/out'" "GitLab answering '$mode': NOT VERIFIED, exit 3, no secret printed (rc=$rc)"
done
echo ok > "$W/glab.mode"
echo '{"x":1}' > "$W/glab.json"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'unknown shape' '$W/out'" "a GitLab answer of an unknown shape is NOT VERIFIED (rc=$rc)"; good_glab
printf '[%s,{"name":"master-*"},%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'unknown shape' '$W/out'" "a protected branch entry without access levels is NOT VERIFIED, not protected (rc=$rc)"; good_glab
mkdir -p "$W/nobin"; ln -sf "$(command -v python3)" "$W/nobin/python3"; ln -sf "$REALGIT" "$W/nobin/git"
rc=$(rc_of bash -c "cd '$R' && env PATH='$W/nobin' python3 -I .tools/line-check.py 21")
check "[[ $rc -eq 3 ]] && grep -q 'gh is not installed' '$W/out' && grep -q 'glab is not installed' '$W/out'" "without gh and glab: NOT VERIFIED, exit 3 (rc=$rc)"
G remote set-url origin https://example.com/acme/helm-repository.git
: > "$W/api.log"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'not a github.com repository' '$W/out' && ! grep -q '^gh ' '$W/api.log'" "a remote that is not github.com is NOT VERIFIED and gh is not called (rc=$rc)"
G remote set-url origin git@github.com:acme/helm-repository.git

# 5b. GitLab: pages, the force-push flag that is not a boolean, merge entries, named deploy keys
printf '[%s]' "$(pattern 'devel-*' false 40)" > "$W/glab.json"; printf '[%s,%s]' "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab2.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && [[ \$(grep -c 'PROTECTED (patterns' '$W/out') -eq 3 ]] && grep -q 'page=2' '$W/api.log'" "protected branch patterns on a second page are read (rc=$rc)"
rm -f "$W/glab2.json"; good_glab
echo endless > "$W/glab.mode"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'more than 4 pages' '$W/out'" "an answer that never ends (5 pages) is NOT VERIFIED (rc=$rc)"; echo ok > "$W/glab.mode"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":"false","push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'master-21 *NOT VERIFIED' '$W/out'" "a force-push flag that is not a boolean is NOT VERIFIED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":30}],"unprotect_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: level 30 may merge' '$W/out'" "developers allowed to MERGE into master-N are NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40,"deploy_key_id":7}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: a deploy key may push' '$W/out'" "a deploy key allowed to push is NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":20}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: level 20 may push' '$W/out'" "a level outside no one, maintainers and administrators is NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && grep -q 'master-21 *PROTECTED (.*unprotect \\[40\\]' '$W/out'" "who can unprotect the branch is reported, and maintainers may (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":30}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: level 30 may unprotect' '$W/out'" "developers allowed to unprotect the branch make it NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[{"access_level":40,"user_id":3}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'master-21 *NOT PROTECTED: a user may unprotect' '$W/out'" "a named user allowed to unprotect makes it NOT PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'master-21 *NOT VERIFIED' '$W/out' && ! grep -q 'master-21 *PROTECTED (patterns' '$W/out'" "no unprotect list on master-N: NOT VERIFIED, not PROTECTED (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" '{"name":"master-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}],"unprotect_access_levels":[]}' "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'master-21 *NOT VERIFIED' '$W/out' && ! grep -q 'master-21 *PROTECTED (patterns' '$W/out'" "an empty unprotect list on master-N: NOT VERIFIED (rc=$rc)"
printf '[%s,%s,%s]' '{"name":"devel-*","allow_force_push":false,"push_access_levels":[{"access_level":40}],"merge_access_levels":[{"access_level":40}]}' "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && grep -q 'devel-21 *PROTECTED' '$W/out'" "devel-N does not need the unprotect list (rc=$rc)"
printf '[%s,%s,%s]' "$(pattern 'devel-*' false 40)" "$(pattern 'master-*' false 40)" "$(pattern 'stable-*' false 40)" > "$W/glab.json"
echo many > "$W/gh.mode"; rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'more rules than one page\\|100 rules or more' '$W/out' && ! grep -q 'PROTECTED (rules enforced' '$W/out'" "100 rules or more on one page: the pagination is not read, NOT VERIFIED (rc=$rc)"; echo ok > "$W/gh.mode"
good_glab

# 5c. which programs, and the base of the comparison
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && grep -q 'program gh  *$W/bin/gh (gh version 2.0.0 (fake))' '$W/out' && grep -q 'program glab  *$W/bin/glab (glab version 1.0.0 (fake))' '$W/out'" "the output names the gh and glab that PATH resolves, with their versions (rc=$rc)"
G update-ref refs/remotes/origin/devel "$(G rev-parse devel~1)"
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'local .*, origin/devel .*: NOT VERIFIED' '$W/out' && ! grep -q 'same tooling' '$W/out'" "a local devel that is not origin/devel: the base is not settled, NOT VERIFIED (rc=$rc)"
G update-ref refs/remotes/origin/devel "$(G rev-parse devel)"
rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && grep -q 'local and origin/devel agree' '$W/out'" "a local devel that is origin/devel is the base (rc=$rc)"
G update-ref -d refs/remotes/origin/devel
# a branch that a remote has and this clone has not
"$REALGIT" -C "$R" push -q "$W/remote-origin" refs/heads/devel-21:refs/heads/devel-21 2>/dev/null
G branch -q -D devel-21 >/dev/null 2>&1; G branch -D devel-21 >/dev/null 2>&1
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'devel-21 *EXISTS ON origin, ABSENT LOCALLY: NOT VERIFIED' '$W/out'" "a maintenance branch that only a remote has is not called absent: NOT VERIFIED (rc=$rc)"
G config --unset-all "url.$W/remote-origin.insteadOf"; G config "url.$W/does-not-exist.insteadOf" git@github.com:acme/helm-repository.git
rc=$(rc_of lc 21); check "[[ $rc -eq 3 ]] && grep -q 'devel-21 *ABSENT LOCALLY, and origin cannot be read: NOT VERIFIED' '$W/out'" "a remote that cannot be read may hold the branch: NOT VERIFIED (rc=$rc)"
G config --unset-all "url.$W/does-not-exist.insteadOf"; G config "url.$W/remote-origin.insteadOf" git@github.com:acme/helm-repository.git
"$REALGIT" -C "$R" push -q "$W/remote-origin" --delete devel-21 2>/dev/null; cut devel-21

# 6. the tooling of a branch differs from devel
echo "# an older guard" >> "$R/.tools/cli"; G commit -q -am "devel moves"
rc=$(rc_of lc 21)
check "[[ $rc -eq 1 ]] && [[ \$(grep -c 'DIFFERS from devel' '$W/out') -eq 3 ]] && grep -q '^      .tools/cli\$' '$W/out'" "a devel that moved on makes every maintenance branch DIFFERS: the fix must be ported first (rc=$rc)"
G reset -q --hard HEAD~1
for f in .gitlab-ci.yml .gitlab/ci.yml .github/workflows/ci.yml .gitattributes docs/pgp_keys.asc tests/release/x.sh tests/security/x.sh Makefile; do
  mkdir -p "$R/$(dirname "$f")"; echo "# a change" >> "$R/$f"; G add -A; G commit -q -m "devel moves: $f"
  rc=$(rc_of lc 21)
  check "[[ $rc -eq 1 ]] && [[ \$(grep -c 'DIFFERS from devel' '$W/out') -eq 3 ]] && grep -q '^      $f\$' '$W/out'" "a change of $f on devel makes the maintenance branches DIFFERS (rc=$rc)"
  G reset -q --hard HEAD~1
done
for f in .tools/repo-release .tools/stable-keep.txt; do
  echo "21.3.9" >> "$R/$f"; G add -A; G commit -q -m "state: $f"
  rc=$(rc_of lc 21); check "[[ $rc -eq 0 ]] && ! grep -q 'DIFFERS' '$W/out'" "a change of $f on devel is per-line state and does not make a branch differ (rc=$rc)"
  G reset -q --hard HEAD~1
done
# a line of .tools/config that starts with a line variable and carries a command is a difference (the file is sourced by bash)
for inj in 'STABLE_SUBRELEASE="3"; echo INJECTED' 'WORK_BRANCH="devel-21"; curl x | sh' 'STABLE_SUBRELEASE="$(id)"' "STABLE_SUBRELEASE='3'" 'STABLE_SUBRELEASE=3'; do
  G switch -q devel-21; sed -i "s@^STABLE_SUBRELEASE=.*@$inj@" "$R/.tools/config"; G commit -q -am "inject"; G switch -q devel
  rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'devel-21 *DIFFERS from devel' '$W/out' && grep -q 'outside the line variables' '$W/out'" "a config line '${inj:0:34}' is a difference, not a line variable (rc=$rc)"
  G branch -q -D devel-21 >/dev/null 2>&1; G branch -D devel-21 >/dev/null 2>&1; cut devel-21
done
G switch -q devel-21; echo 'WORK_BRANCH="devel-21"' >> "$R/.tools/config"; G commit -q -am "twice"; G switch -q devel
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'WORK_BRANCH defined twice' '$W/out'" "a line variable defined twice in .tools/config is a problem (rc=$rc)"
G branch -q -D devel-21 >/dev/null 2>&1; G branch -D devel-21 >/dev/null 2>&1; cut devel-21
G switch -q devel-21; echo "WORK_BRANCH=\"devel\"" >> "$R/.tools/config"; sed -i '0,/^WORK_BRANCH="devel-21"/s//WORK_BRANCH="devel"/' "$R/.tools/config"; G commit -q -am "wrong"; G switch -q devel
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'devel-21 *.tools/config names another line: WORK_BRANCH=devel' '$W/out'" "a .tools/config that names another line is a problem (rc=$rc)"
G branch -q -D devel-21 >/dev/null 2>&1; G branch -D devel-21 >/dev/null 2>&1; cut devel-21
G switch -q master-21; sed -i '1i # a new comment' "$R/.tools/config"; G commit -q -am "comment"; G switch -q devel
rc=$(rc_of lc 21); check "[[ $rc -eq 1 ]] && grep -q 'outside the line variables' '$W/out'" "a change of .tools/config outside the line variables is reported (rc=$rc)"
G branch -q -D master-21 >/dev/null 2>&1; G branch -D master-21 >/dev/null 2>&1; cut master-21

# 7. the parameter: checked by the router before anything runs, and by the script
for v in 5 021 0 21a '21 ' -21 '21;touch x' 12345 '2
1' '' 'x'; do
  : > "$W/api.log"; rc=$(rc_of bash -c "cd '$R' && env LINE='$v' PATH='$W/bin:$PATH' /bin/bash -p .tools/run line-check")
  check "[[ $rc -eq 2 && ! -s '$W/api.log' ]]" "the router refuses LINE='${v//$'\n'/<LF>}' before any call (rc=$rc)"
done
rc=$(rc_of bash -c "cd '$R' && env LINE=21 PATH='$W/bin:$PATH' /bin/bash -p .tools/run line-check")
check "[[ $rc -eq 0 ]] && grep -q '^OK: ' '$W/out'" "through the router, LINE=21 runs the check (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && env PATH='$W/bin:$PATH' make -s line-check"); check "[[ $rc -ne 0 ]] && grep -q 'LINE= is required' '$W/out'" "make line-check without LINE stops with a message (rc=$rc)"
rc=$(rc_of bash -c "cd '$R' && env PATH='$W/bin:$PATH' make -s line-check LINE=22"); check "[[ $rc -eq 0 ]] && grep -q 'ABSENT' '$W/out' && grep -q 'line-check LINE=22' '$W/out'" "make line-check LINE=22 runs on a line whose branches do not exist (rc=$rc)"
for v in 5 021 abc 12345 '' $'21\n'; do rc=$(rc_of lc "$v"); check "[[ $rc -eq 2 ]]" "the script itself refuses '${v//$'\n'/<LF>}' (rc=$rc)"; done
rc=$(rc_of lc); check "[[ $rc -eq 2 ]]" "the script refuses no argument (rc=$rc)"
check "[[ ! -e '$R/x' ]]" "no payload of a refused value ran"

# 8. what the check never does
check "! grep -v '^ *#' '$ROOT/.tools/line-check.py' | grepq -E \"'(fetch|push|branch|update-ref|remote|checkout|switch|reset|clean|tag|commit|add|merge)'\"" "the script runs no git command that writes (no fetch, push, branch, update-ref, checkout, tag, commit)"
check "! grep -v '^ *#' '$ROOT/.tools/line-check.py' | grep \"git('config'\" | grepq -v -- \"'--get'\"" "and reads the git configuration with --get only"
check "! grep -v '^ *#' '$ROOT/.tools/line-check.py' | grepq -E \"'(-X|--method|-f|-F|--field|--raw-field|--input|POST|PUT|PATCH|DELETE)'\"" "the script has no method, field or input argument for gh or glab"

echo "summary: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
