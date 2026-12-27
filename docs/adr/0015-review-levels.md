# ADR-0015 Review levels: MINIMAL, NORMAL and ADVANCED

- Status: accepted (2026-12-20). The owner decided the levels and their rules on 2026-12-20. C1 to C9 are as the owner confirmed them on
  2026-12-20, from the text of the security review of the design, 2026-12-20. Version 2 (2026-12-22) applied the security verdict and the
  quality verdict on version 1. Version 3 (2026-12-22) restores the round rule of the owner in Decision 7, separate from C6, and makes the
  MINIMAL list agree with C2; the decisions are unchanged.
- Deciders: the owner, with the release lead
- Reviewed: the design was reviewed on 2026-12-20 by the security reviewer at ADVANCED level, and the owner confirmed its corrections
  C1 to C9 (Decision 6). Version 1 was reviewed at ADVANCED level by the security reviewer (NO-GO on one must-fix, fixed in this
  version) and by the quality reviewer (GO, its LOW items fixed in this version).
- Relates to: [ADR-0006](0006-internal-pins-previous-published-version.md) (pins, and the reason a chart version bump opens a wave),
  [ADR-0014](0014-version-scheme-and-release-lines.md) (the first release of a line)

## Context

A patch takes the time of its reviews, not the time of its tests. A patch that touches a risky area can go through several versions.
Each version repeats the work: mutation runs (deliberate faults put into the code to check that the tests catch them, which take
hours on a loaded machine), lens reviews (independent reviews of the same patch, each from one angle), and a full suite run by three
sessions. Most changes to a chart (an `appVersion`, a README, a comment) carry no new right, and they went through the same process as
an identity-provider change. The levels cut the work where the risk does not need it, and keep the full process for the changes that
grant or widen a right, or that change a release gate.

## Decision

1. **Three levels: MINIMAL, NORMAL and ADVANCED.** Every review states its level. The level is the highest rule that matches the diff:
   a reviewer may raise a level, never lower it. The owner may raise a level freely. A lower level, or a GO given by the owner in a
   session, is written as a **register line**: one entry of the register of reviewed patches, which records each GO and each owner
   decision that lowers a level or passes an open item. The file and the format of the register are defined by the enforcement patch
   (Decision 8).

2. **Charts: the version digit sets a floor, a risk flag raises it.**
   - X (a new line, for example 22.0.0): ADVANCED.
   - Y (a new compatibility wave): NORMAL at least.
   - Z (an atomic change): MINIMAL, unless a risk flag raises it.
   - The risk flag keeps the version a Z. A Y bump would open a wave for the whole repository and block the release until the
     dependencies are published in it (ADR-0006, ADR-0014), so the flag raises the level and not the digit.

3. **Charts: the risk flags.** The flags of C3 of the security review are in this decision; the C3 of this ADR (Decision 6) is the
   operator CSV rule.
   - **ADVANCED** (anything that grants or widens a right, or that changes a gate others trust):
     - RBAC: Role, ClusterRole and their bindings; the roles of an AppProject;
     - SCC; ServiceAccounts and `automountServiceAccountToken`; securityContext (privileged, allowPrivilegeEscalation, capabilities,
       runAsUser 0, hostNetwork, hostPID, hostIPC, hostPath volumes); the `pod-security.kubernetes.io/*` labels of a namespace;
     - identity providers and OAuth; NetworkPolicy; admission webhooks; tenant-keyed caches;
     - namespace labels that grant rights: `argocd.argoproj.io/managed-by`, `openshift.io/cluster-monitoring`;
     - AppProject: sourceRepos, destinations, clusterResourceWhitelist and namespaceResourceWhitelist, and their blacklists
       (clusterResourceBlacklist, namespaceResourceBlacklist), roles; an Application's syncPolicy (automated, prune, selfHeal),
       finalizers and targetRevision ranges;
     - OLM: OperatorGroup (its target namespaces), CatalogSource, and an installPlanApproval change from Manual to Automatic;
     - node and cluster configuration: MachineConfig, KubeletConfig, the cluster configuration (OAuth, APIServer, Proxy, Image:
       allowed or insecure registries), ImageContentSourcePolicy, ImageDigestMirrorSet, ImageTagMirrorSet, HelmChartRepository;
     - cluster-wide objects: CRDs, APIService, ConsolePlugin, ConsoleLink, ConsoleYAMLSample;
     - exposure: Routes and Ingress (termination, an insecure edge that is allowed), Services of type LoadBalancer or NodePort;
     - any change to a chaos scenario, its targets, its schedule or its nothing-runs-by-default setting; the removal of a ResourceQuota
       or a LimitRange.
   - **NORMAL**:
     - a template that renders a Secret or a credential; a new or changed image (pin or digest); a new chart; a new dependency or a
       dependency change; a BREAKING row in the History;
     - an operator channel or startingCSV bump (Decision 6 gives its guards); an installPlanApproval change from Automatic to Manual;
       a startingCSV pin;
     - a value in any `values*.yaml` file of a chart (`values.yaml`, `values-*.yaml`, the files that users deploy with `-f`), when its
       default changes a key named enabled, rbac, serviceAccount, securityContext, privileged, host*, image, repository, registry, tag,
       digest, url, endpoint, insecure, tls, verify, password, secret, token, key, cert, namespace, groups, users or scc; the key name
       decides, not a judgement;
     - any file under `examples/` or `examples/argocd/` of a chart: the cluster-argocd values-app files are generated from them and
       users deploy them.
   - **MINIMAL** (the list of C2 of the security review, Decision 6): the README and the docs text, the comments, a History row that is not BREAKING,
     and the `appVersion` of a chart that installs no operator. An `appVersion` bump of an operator chart is NORMAL, with the CSV
     permission diff of Decision 6, because it installs a new ClusterServiceVersion whose permissions OLM grants.
   - **MINIMAL is an allow-list. Unknown is NORMAL**: a file, a kind or an area that no rule names is NORMAL, never MINIMAL.

4. **Tooling: the level is set by area.**
   - **MINIMAL**: docs and comments; a test that only adds a check.
   - **NORMAL**: tooling code that guards no release (status, reports, generators, history-prune, the report-only ci-check output); the
     text of every skill that signs, publishes, merges, tags, pushes or syncs (the WRITERS set of `tests/release/skills.sh`) and of
     `.claude/skills/_shared/release-rules.md`; a change to `tests/release` or `tests/security` that removes or weakens a check; the text
     of the `CLAUDE.md` files, of `docs/adr` and of `docs/contribute-conventions.md`, where they state a rule that sessions or the owner
     follow.
   - **ADVANCED**: the release guards and everything they trust: `.tools/run`; the release, publish, signing and upload paths of
     `.tools/cli`; `cli-s3`; `index-guard`; the release-status gates; `bump-pins`; `stable-keep`; the signing and tag verification;
     `.claude/settings.json` (the permission rules); the Makefile; the CI workflows and their pins; `.tools/config` (signing, keys,
     buckets, profiles, the stable-keep rule, the branches); `docs/pgp_keys.asc`; `.gitlab-ci.yml` and `.gitlab/`; `.githooks`;
     `.claude/hooks`; `docs/repos` and `artifacthub-repo.yml`; `.tools/generate-values-app.py`; any ci-check gate that is removed or
     weakened (a report-only change is NORMAL); the review-level script, its lists and its tests.

5. **What each level runs.**

   | | MINIMAL | NORMAL | ADVANCED |
   |---|---|---|---|
   | Security | leak check on the whole diff since the last release of the chart (gitleaks and sensitive terms, values masked); the internal pins checked; no new `http://` or unpinned image | the MINIMAL checks, plus one review of the diff by the security reviewer with the checklist of the global rules (threat categories, fallbacks that fail closed) | the NORMAL checks, plus three independent lens reviews (threat model; RBAC and failure modes; secrets and supply chain), each finding checked by a test or a mutation |
   | Code and tests | the render diff against the last release tag (defaults and every `values-*.yaml`), ci-check static, schema and conventions, `helm lint` of the changed charts | the MINIMAL checks, plus the full suite once, run by the author; a reviewer reruns only what the diff touches | the NORMAL checks, plus the full suite by the author and by the security reviewer; mutants on the changed functions (quality reviewer); the signature suites by the owner |
   | Quality and docs | the History row, the comments, the conventions report | the MINIMAL checks, plus one review by the quality reviewer (README sections, Values files, examples) | the NORMAL checks, plus a review by the quality reviewer with probes, and the docs of every new gate |
   | Who decides | the owner approves the output of the script (no peer review) | the GO of the security reviewer and of the quality reviewer | the GO of both, after the lens reviews and the mutants |

   Mutants (the deliberate faults of Context) and lens reviews run at ADVANCED only.

6. **Corrections of the security review of 2026-12-20 (C1 to C9, confirmed by the owner; C3 amended as noted).**
   - **C1** The level is computed from the effect too. The chart is rendered (defaults and every `values-*.yaml`, last release tag against
     HEAD), and the render diff is classified by kind and field. The source diff still raises the level as well: the two only add up.
   - **C2** Unknown is NORMAL. A script error, a render failure or a missing last release tag is an exit 1, never MINIMAL. MINIMAL is an
     allow-list (Decision 3).
   - **C3** Operator channel and CSV changes. A channel or startingCSV bump is NORMAL, under two guards. (1) The review gets the diff of the
     CSV permissions between the installed CSV and the new one (clusterPermissions, permissions, installModes, webhooks, owned CRDs):
     the owner provides it, or a helper outside the sandbox does (`make csv-diff CHART=`, an `opm` render of the catalog without a
     cluster). Without that diff the item is NOT VERIFIED and the level goes up to ADVANCED. (2) An installPlanApproval change from Manual
     to Automatic stays ADVANCED, because it removes the owner's approval of every later CSV. An installPlanApproval change from Automatic
     to Manual is NORMAL: a tightening that the release lead relayed as an owner decision of 2026-12-20. OperatorGroup and CatalogSource
     changes stay ADVANCED.
   - **C4** Added to NORMAL: the value keys of Decision 3, `examples/` and `examples/argocd` of a chart, the text of the writer skills and
     of `_shared/release-rules.md`, the tests that remove or weaken a check, and the text of the `CLAUDE.md` files, `docs/adr` and
     `docs/contribute-conventions.md`, where they state a rule that sessions or the owner follow.
   - **C5** Added to ADVANCED: the tooling listed in Decision 4, and every ci-check gate that a change removes or weakens.
   - **C6** A fail-open, a leak, a privilege gain, a broken gate or a wrong security claim of the patch is a **must-fix**, found at any
     round, in new or old code of the patch. It is never frozen out (Decision 7).
   - **C7** A security should-fix moved to a follow-up is listed in the verdict with its area. The next NORMAL or ADVANCED release in that
     area waits for the follow-up, unless the owner accepts the item in a register line.
   - **C8** The owner may raise a level freely. A lower level, and an owner's confirmation given in a session, are written as a register
     line, so that a later session and the script can see them.
   - **C9** The MINIMAL checks include the internal pins and gitleaks on the whole diff since the last release of the chart. The level is
     computed on that whole diff, not on the last commit: two MINIMAL commits can add up to a NORMAL change.

7. **Rounds and findings.**
   - Only a must-fix makes a new version: a fail-open, a leak, a privilege gain, a broken gate, or a wrong claim of the patch (the round rule
     of the owner, design section 4). C6 below is a separate list of the same kinds of defect, and it is the only exception to the freeze.
   - Should-fix and low findings go to one grouped follow-up patch, listed in the verdict.
   - NORMAL: at most two rounds. After that the open points go to the owner, who decides: a GO with a follow-up, or a stop. An open C6 item
     passes only by a register line of the owner that names it.
   - ADVANCED: no cap. The list of must-fix items is frozen at the first verdict, but the freeze covers only the classification and the
     should-fix and low items: a C6 item (a fail-open, a leak, a privilege gain, a broken gate or a wrong security claim of the patch) found at
     a later round is still a must-fix. A new must-fix after the first verdict needs evidence
     that the first round could not have seen it: new code in the next version, or a new probe of a frozen item.
   - At most one full suite run per version per session. A reviewer does not rerun what the author's suite run already covered with the
     same bytes, unless the review needs it.

8. **Enforcement (planned, not part of this ADR).** The rules above become code in later patches, each with its own review:
   - `.tools/review-level.sh [--base <ref>]` prints the level of the diff and the rule that matched each file, and runs the MINIMAL checks.
     Exit 0: green. Exit 1: a check failed, or the script failed. Exit 2: the level is above MINIMAL, so a review is needed before a release.
   - `make check LEVEL=` (a read-only router verb) and `make review-level`.
   - Skills: `/chart-check` prints the level; `/release-chart` and `/release-all` refuse to go on when the level of the diff since the last
     release of the chart is above MINIMAL and no GO is recorded: a register line, which the owner's explicit confirmation in the session
     also writes (C8).
   - The register of reviewed patches: its file, its format and the reader of the script are defined by the enforcement patch.
   - Tests: `tests/release/review-level.sh` (one diff fixture per rule, the floor per version digit, raise only).
   - `make csv-diff` (Decision 6, C3).

9. **Until the enforcement lands.** The round rule of Decision 7 and the rule that mutants and lens reviews run at ADVANCED only apply by
   hand. The level is set by hand with Decisions 2 to 4 and the render diff of C1 (defaults and every `values-*.yaml`, last release tag
   against HEAD). An author or a reviewer who is not sure takes the higher level (C2). A release of a chart whose diff is MINIMAL is run
   by the owner, with the checks of the MINIMAL column and his own GO.

## Consequences

- Most chart releases are MINIMAL: a README, a comment, a History row, the `appVersion` of a chart that installs no operator. Those take
  minutes and need no peer review.
- Changes that grant a right, and changes to the release guards, keep the full process. The rounds are capped for NORMAL, and the
  follow-ups are grouped, which cuts most of the churn of versions.
- The level is a claim that a reviewer can raise and never lower. The script, when it exists, computes it from the diff and the render.
- Until the script exists, the classification is manual, so a mistake in it is a review mistake, and C2 says what to do when unsure.

## Not verified

- The script, its tests, `make check`, `make review-level`, `make csv-diff` and the register file do not exist yet. This ADR states what
  they must do.
- The levels have not been measured on a full cycle. The gain stated in the design (most chart releases in minutes) is an estimate.
- The permission diff of an operator CSV (C3) has not been produced for a real channel bump.
- The Automatic-to-Manual rule of C3 came through the release lead as an owner decision. The security reviewer did not hear it in
  the owner's session; it tightens a rule and does not loosen one.
