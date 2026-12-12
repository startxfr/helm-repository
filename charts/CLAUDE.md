# charts/ - CLAUDE.md

Loaded when working under `charts/`. The root `CLAUDE.md` holds the rules every session needs (language, tooling, release guards); this file holds the chart specific ones: the ArgoCD pattern of the `cluster-*` charts, the `values-app-*.yaml` pattern and the chaos charts.

## ArgoCD deployment pattern (cluster-* charts)

Every `cluster-*` README must have a `## Deploy with ArgoCD` section with **one AppProject + three Applications**.

### Operator namespace naming rules (standardized 2026-06)

| Operator catalog / install mode           | Operator namespace                                   | Instance namespace |
| ----------------------------------------- | ---------------------------------------------------- | ------------------ |
| `redhat-operators` (any mode)             | chart-specific (e.g. `openshift-storage`)            | chart-specific     |
| Community/certified — **AllNamespaces**   | `openshift-operators` (no dedicated NS, no OG)       | `default-xxx`      |
| Community/certified — **OwnNamespace**    | `default-xxx` (OG enabled, no `target:`)             | `default-xxx`      |
| Community/certified — **SingleNamespace** | `openshift-xxx-operator` (OG watching `default-xxx`) | `default-xxx`      |

Applied namespaces per chart:
- `cluster-redis` → `default-redis` (OwnNamespace), EE variant → `default-redis-ee`
- `cluster-crunchy` → `default-crunchy` (OwnNamespace)
- `cluster-couchbase` → `default-couchbase` (OwnNamespace, `target:` removed)
- `cluster-mongo` → `default-mongo` (OwnNamespace)
- `cluster-nexus` → `default-nexus` (OwnNamespace)
- `cluster-kubecost` → `default-kubecost` (OwnNamespace)
- `cluster-vault-config` → `default-vault-config` (OwnNamespace, OG enabled)
- `cluster-config/sosreport` → `default-sosreport` (OwnNamespace, `target:` removed)
- `cluster-dvo` → `openshift-operators` (AllNamespaces, OG disabled, project.enabled=false)
- `cluster-mustgather` → `openshift-operators` (AllNamespaces, OG disabled, project.enabled=false)
- `cluster-gpu` → `nvidia-gpu-operator` (AllNamespaces dedicated, OG `all-ns`)

### Application split

| Application            | Wave   | Enabled flags                                 | Destination                 |
| ---------------------- | ------ | --------------------------------------------- | --------------------------- |
| `cluster-xxx-project`  | `"1"`  | `project.enabled: true`, all others `false`   | operator/instance namespace |
| `cluster-xxx-operator` | `"5"`  | `operator.enabled: true`, all others `false`  | operator namespace          |
| `cluster-xxx-app`      | `"10"` | `<feature>.enabled: true`, all others `false` | instance namespace          |

**Critical**: explicitly set all non-relevant flags to `false` in every Application's `helm.values`. Omitting causes `SharedResourceWarning`.

For AllNamespaces operators in `openshift-operators`: set `project.enabled: false` (no project wave needed), `operator.operatorGroup.enabled: false` (global OG already exists).

### Finalizers

- `-operator` and `-app` Applications: add `resources-finalizer.argocd.argoproj.io`
- `-project` Application: **no finalizer** (deadlock risk when namespace is slow to terminate)

**Deletion order**: `-app` first → CR cleanup → `-operator` → `-project`. Never delete operator before CRs (finalizer handler disappears → namespace stuck Terminating).

### ignoreDifferences — common patterns

```yaml
# CR finalizers (all operators add these post-creation)
ignoreDifferences:
  - group: <operator-api-group>
    kind: <CR-kind>
    jsonPointers:
      - /metadata/finalizers
```

ODF StorageCluster (extended — operator mutates many fields):
```yaml
ignoreDifferences:
  - group: ocs.openshift.io
    kind: StorageCluster
    jqPathExpressions:
      - .metadata.finalizers
      - .metadata.annotations["uninstall.ocs.openshift.io/cleanup-policy"]
      - .metadata.annotations["uninstall.ocs.openshift.io/mode"]
      - .spec.version
      - .spec.encryption.keyRotation
      - .spec.managedResources
      - .spec.storageDeviceSets[].replica
```

ODF OperatorGroup (OLM mutates after install, on `-operator` Application):
```yaml
ignoreDifferences:
  - group: operators.coreos.com
    kind: OperatorGroup
    name: openshift-storage
    namespace: openshift-storage
    jsonPointers:
      - /metadata/annotations/olm.providedAPIs
      - /spec/upgradeStrategy
  - group: console.openshift.io
    kind: ConsolePlugin
    name: odf-console
    jqPathExpressions:
      - .spec
      - .metadata.annotations
      - .metadata.labels
```

### CR template sync-waves

| Resource type                    | Wave      |
| -------------------------------- | --------- |
| Namespace / Project              | `-10`     |
| OperatorGroup                    | `-6`      |
| Subscription / CSV               | `-5`      |
| Secrets, RBAC, ServiceAccount    | `1`       |
| Jobs (e.g. node labeler)         | `5`       |
| ConsolePlugin                    | `10`      |
| Main CR (StorageCluster, Kafka…) | `15`      |
| Secondary CRs (topics, realms…)  | `30`–`50` |

Do **not** declare `finalizers` in CR templates — operators manage them.

### Known issues / OLM drift

- OperatorGroup gets extra OLM annotations after creation → ArgoCD OutOfSync on OperatorGroup — **expected, do not fix**.
- `additionalLabels` as YAML map causes `wrong type for value; expected string` in namespace templates → override with `additionalLabels: ""` in Application inline values.
- `vault-config-operator` only supports AllNamespaces → use `openshift-operators` with `operator.operatorGroup.enabled: false`; dedicated OG causes `UnsupportedOperatorGroup` CSV failure.
- `cluster-vault` noinfra: `vault.global.enabled: false` disables ALL vault components → must override `vault.global.enabled: true` in vault-app inline values.
- AppProjects can be pruned by app-of-apps. If `InvalidSpecError: project does not exist`, re-apply AppProject and force-refresh the Application.
- OCP injects `imagePullSecrets`/`secrets` into ServiceAccount `default` → add `ignoreDifferences` on jsonPointers `/imagePullSecrets` and `/secrets` for the project wave Application.
- **Secrets leaking across waves**: when `values-startx_noinfra.yaml` sets `externalComponents.*.enabled: true`, the operator wave must explicitly override each sub-key to `false` (not just the parent `enabled: false`).

### ODF prerequisite — node labeling

```bash
oc label node <node-name> cluster.ocs.openshift.io/openshift-storage='' --overwrite
```

### Emergency cleanup — stuck Terminating namespaces

```bash
# Remove finalizer from stuck CR
oc patch <cr-kind> <cr-name> -n <namespace> \
  --type=json -p '[{"op":"remove","path":"/metadata/finalizers"}]'

# Remove resources-finalizer from stuck Applications
oc get applications.argoproj.io -n openshift-gitops -o json | \
  python3 -c "
import json,sys
d=json.load(sys.stdin)
for item in d['items']:
    if item['metadata'].get('deletionTimestamp') and item['metadata'].get('finalizers'):
        print(item['metadata']['name'])
" | xargs -I{} oc patch application.argoproj.io {} -n openshift-gitops \
  --type=json -p '[{"op":"remove","path":"/metadata/finalizers"}]'
```

## cluster-argocd values-app pattern (2026-06)

The `cluster-argocd` chart provides a unified deployment model for all other charts via ArgoCD. Each chart with ArgoCD examples now has a corresponding **`values-app-<chart>.yaml`** file.

### Structure of values-app-*.yaml files

```yaml
argocd_project:
  enabled: false
  list:
    - name: 'infra-<short-name>'  # prefix varies: infra- for cluster-*, chaos- for chaos-*, app- for example-*
      namespace: 'openshift-gitops'
      sourceRepos: [...]
      destinations: [...]
      clusterResourceWhitelist: [...]  # optional

application:
  enabled: false
  list:
    - name: 'infra-<short-name>-project'  # Project wave (no finalizer)
      project: '<original-chart-name>'     # e.g., 'cluster-quay'
      source:
        repo: 'https://gitlab.com/startx1/helm.git'
        chart: '<chart-name>'
        rev: '21.3.x'
      helm: |
        valueFiles:
          - values-app-<chart>.yaml
        parameters:
          - name: context.cluster
            value: "example"
          - name: context.environment
            value: "dev"
          - name: argocd_repocreds.enabled
            value: "true"
          - name: argocd_project.enabled
            value: "true"
          - name: application.enabled
            value: "true"
        values: |
          project:
            enabled: true
    - name: 'infra-<short-name>-operator'  # Operator wave (with finalizer)
      # ... similar structure with operator.enabled: true
    - name: 'infra-<short-name>-app'       # Application wave (with finalizer)
      # ... similar structure with feature flags
```

### Naming conventions

- **AppProject name**: Strip `cluster-`/`example-` prefix, apply type prefix:
  - `cluster-*` → `infra-<name>` (e.g., `cluster-quay` → `infra-quay`)
  - `chaos-*` → `chaos-<name>` (e.g., `chaos-cerberus` → `chaos-cerberus`)
  - `example-*` → `app-<name>` (e.g., `example-sxapi` → `app-sxapi`)
- **Application names**: Same prefixing logic + `-project`/`-operator`/`-app` suffix
- **ValueFiles**: Point to `values-app-<chart>.yaml` for each Application (enables nested deployments)

### Process for new charts

1. Chart gets `## Deploy with ArgoCD` examples section in README.md
2. Examples extracted to `charts/<name>/examples/argocd/` via `process_argocd.py`
3. **Auto-generate** `values-app-<chart>.yaml` in `charts/cluster-argocd/`:
   ```bash
   python3 /tmp/generate_values_app_v3.py
   # or add manually following the pattern above
   ```
4. **Optional variants** (e.g., security, custom values): `values-app-<chart>-<variant>.yaml`
   - Example: `values-app-cluster-quay-sec.yaml` (uses `values-startx_noinfra-secvuln.yaml` instead of `values-startx_noinfra-quay.yaml`)
5. Add an entry to `values-aoa-infra-min.yaml` / `values-aoa-infra-all.yaml` (or other `values-aoa-infra-*.yaml` files) to test/deploy the chart

### Coverage and source aliases

One `values-app-<chart>.yaml` per chart with ArgoCD examples (`ls charts/cluster-argocd/values-app-*.yaml`).
Variants such as `values-app-cluster-quay-sec.yaml` come on top. In `application.list[].source` the template reads `repo` / `rev`
(aliases `repoURL` / `targetRevision`, default repository `https://gitlab.com/startx1/helm.git` on `master`): set the revision explicitly (`stable`).

Example-* charts (11 total) have no ArgoCD examples — not included.

---

## Chaos chart specifics

| Chart            | Tool        | Role                                                                       |
| ---------------- | ----------- | -------------------------------------------------------------------------- |
| `chaos-cerberus` | Cerberus    | Watchdog — global cluster health check via API (go/no-go signal)           |
| `chaos-kraken`   | krkn        | Chaos engine — one-shot Job, engine `core` (krkn image) or `hub` (krkn-hub) |
| `chaos-pipeline` | Tekton      | Chaos pipelines `chaos-infra` / `chaos-application` (krkn tasks, cerberus gate) |
| `chaos-litmus`   | Litmus      | Chaos engineering platform — portal + workflows + scheduler                |
| `chaos-mesh`     | Chaos Mesh  | GUI-driven chaos engine — PodChaos, NetworkChaos, TimeChaos CRs            |
| `chaos-monkey`   | Kube-monkey | Random pod terminator — opt-in via Deployment labels during business hours |

Every chaos chart README must have `## Usage examples` (after the values dictionary, before `## Deploy with ArgoCD`; `## History` stays last) with minimum 3 examples: (1) default/full stack, (2) minimal, (3) advanced, and an **Upstream project** line (repository, version, image) under the description.

Rules for the krkn based charts (`chaos-cerberus`, `chaos-kraken`, `chaos-pipeline`):
- Generic only: no cluster name, cloud identifier, customer or application name in templates, values or examples. Application targets are values or pipeline parameters.
- Nothing runs by default: every scenario is `enabled: false` in `chaos-kraken`; `chaos-pipeline` never renders a `PipelineRun` (start runs with `examples/tekton/*.yaml`, `generateName`).
- No scenario shipped by default targets etcd or control plane nodes.
- Images: krkn pinned by tag and digest; cerberus pinned by digest (no versioned tag upstream); krkn-hub by tag (rolling tags rebuilt weekly, a pinned digest can disappear).
- The krkn configuration reference is `config/config.yaml` of the krkn-chaos/krkn repository (also in the image), not the website.
- The krkn and cerberus containers run unprivileged on a writable copy in `/tmp` (the images expect a fixed user); no custom SCC. Exception: node level scenarios (hog, network chaos, time) start privileged helper pods, so the chart binds its service account to the standard `privileged` SCC in `privilegedNamespaces` when such a scenario is enabled (`privilegedWorkloads: auto`). Access is the chart service account with a dedicated ClusterRole (`rbac.extraRules`, `rbac.clusterAdmin`).

---
