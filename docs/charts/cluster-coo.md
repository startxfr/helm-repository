# ![cluster-coo](https://helm-repository.readthedocs.io/en/latest/img/cluster-coo.svg "Cluster Chart : Cluster Observability Operator") Cluster Chart : Cluster Observability Operator
[![Artifacthub](https://img.shields.io/badge/ArtifactHub-STARTX_cluster--coo-8A2BE2.svg)](https://artifacthub.io/packages/search?ts_query_web=cluster+coo+startx)

Configure the Cluster Observability Operator with the monitoring stacks of the application workloads, the Thanos queriers, the Perses dashboards, the observability console plugins and the observability installers.

This chart is part of the [cluster-xxx startx helm chart series](https://helm-repository.readthedocs.io#cluster-helm-charts) that doesn't necessarily deploy pods but rather represent a cluster configuration state orchestrated by gitops tools like ArgoCD.

Custom Prometheus instances (a `Prometheus` resource managed by a Prometheus operator installed next to the one of OpenShift) are
not supported on OpenShift. Standalone, fully configurable Prometheus instances are provided by the Red Hat
**Cluster Observability Operator** (COO): its `MonitoringStack` resource deploys a highly available Prometheus (with a Thanos
sidecar) and an Alertmanager that are independent from the platform monitoring and from the user workload monitoring, and that
can be deployed next to them. The operator also adds observability pages to the OpenShift console and deploys Perses dashboards.
This chart installs the operator and manages:

- the **monitoring stacks** (`MonitoringStack`) and the RBAC they need (federation of the platform metrics, discovery limited to some namespaces)
- the **scrape configuration** of the workloads (`ServiceMonitor`, `PodMonitor`, `ScrapeConfig`, `Probe`), their **rules**
  (`PrometheusRule`) and the **routing of the alerts** (`AlertmanagerConfig`), linked to a stack with a label
- the **global query endpoints** (`ThanosQuerier`)
- the **console plugins** of the operator (`UIPlugin`): monitoring (Perses dashboards, incident detection, ACM alerting),
  logging, distributed tracing, troubleshooting panel and dashboards
- the **Perses dashboards** and their data sources (`PersesDashboard`, `PersesDatasource`, `PersesGlobalDatasource`)
- the **observability installers** (`ObservabilityInstaller`, Technology Preview), which deploy the tracing stack
- the **network policies** opening the metrics ports of the workloads, the optional **routes** and the **secrets** (from values or
  through an `ExternalSecret`)

This chart replaces [cluster-prometheus](https://helm-repository.readthedocs.io/en/latest/charts/cluster-prometheus), with the
same values for the resources the two charts share (see [Migration from cluster-prometheus](#migration-from-cluster-prometheus)).

## Requirements and guidelines

Read the [startx helm-repository homepage](https://helm-repository.readthedocs.io) for
more information on how to use these resources.

### Prerequisites

- Access to the `redhat-operators` catalog of the software catalog
- `cluster-admin` privileges
- A storage class when the stacks use a persistent volume (`spec.prometheusConfig.persistentVolumeClaim`)
- At least two nodes matching the node selector of a stack: its Prometheus pods and its Alertmanager pods are always scheduled on
  distinct nodes (two replicas each by default)
- For the console plugins: a `LokiStack` for the logging plugin (see [cluster-loki](https://helm-repository.readthedocs.io/en/latest/charts/cluster-loki)),
  a `TempoStack` or a `TempoMonolithic` instance for the distributed tracing plugin
- For an observability installer: an object storage (S3, Azure or Google Cloud Storage) and its credentials

The operator only supports the `AllNamespaces` install mode. It is installed in the `openshift-cluster-observability-operator`
namespace, created by the `operatorNamespace` block with the `openshift.io/cluster-monitoring` label. The stacks run in the
`default-coo` namespace created by the `project` sub-chart.

### The monitoring.rhobs API group

The operator ships its own copy of the Prometheus operator, with the same resources in a different API group: `monitoring.rhobs`
instead of `monitoring.coreos.com`. A stack only reads the `monitoring.rhobs` resources: an existing `ServiceMonitor` of the
`monitoring.coreos.com` group (the one handled by the monitoring of OpenShift) is ignored and must be declared again with this
chart. The specifications are identical.

### How a stack selects what it monitors

| Setting of the stack             | Role                                                                                                                                         | Default of the operator                              |
| -------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------- |
| `spec.resourceSelector`          | Labels of the `ServiceMonitor`, `PodMonitor`, `ScrapeConfig`, `Probe`, `PrometheusRule` and `AlertmanagerConfig` resources read by the stack | not set: no scrape configuration and no rule is read |
| `spec.namespaceSelector`         | Labels of the namespaces where these resources are read                                                                                      | not set: the namespace of the stack                  |
| `spec.createClusterRoleBindings` | With a namespace selector, bind the Prometheus service account to a cluster role reading the services, endpoints and pods of every namespace | `CreateClusterRoleBindings`                          |

This chart links the resources to the stacks with the `monitoring.rhobs/stack` label:

- when `spec.resourceSelector` is not set, the chart selects `monitoring.rhobs/stack: <name of the stack>`
- every `serviceMonitors`, `podMonitors`, `scrapeConfigs`, `probes`, `prometheusRules` and `alertmanagerConfigs` item declared
  with `stack: <name>` gets this label

The namespaces are selected with their own labels (`matchLabels`), by name with the `kubernetes.io/metadata.name` label that
every namespace carries (`matchExpressions`), or all at once with an empty selector (`{}`).

To avoid the cluster wide read access, set `spec.createClusterRoleBindings: NoClusterRoleBindings` and list the monitored
namespaces in `monitoredNamespaces`: the chart binds the cluster role of the stack in these namespaces only.

### Workloads attached to a user-defined network

A pod of a namespace attached to a **primary** user-defined network (`UserDefinedNetwork` or `ClusterUserDefinedNetwork`) keeps an
address on the default pod network, and this is the address Kubernetes publishes in the pod status and in the endpoints of the
services. Prometheus therefore discovers this address, but OVN-Kubernetes only lets the kubelet health checks reach it: without any
other setting, the targets are discovered and every scrape times out. To monitor these workloads:

1. Keep the stack in a namespace of the default pod network (the `default-coo` project). A stack running inside a
   user-defined network cannot scrape its own components, reach its Alertmanager or reach the discovered targets.
2. Open the metrics port of the workload pods on the default network with the `k8s.ovn.org/open-default-ports` annotation, set in
   the pod template of the workload:

   ```yaml
   spec:
     template:
       metadata:
         annotations:
           k8s.ovn.org/open-default-ports: |
             - protocol: tcp
               port: 8080
   ```

3. Declare the `ServiceMonitor` or `PodMonitor` in the namespace of the workload, as for any other namespace, and make this
   namespace match the namespace selector of the stack (the [cluster-cudn](https://helm-repository.readthedocs.io/en/latest/charts/cluster-cudn)
   chart sets labels on the namespaces it creates).

Keep in mind:

- the opened port is reachable by every pod of the default network, and the network policies of the namespace do not filter it:
  only open the metrics port, and protect the metrics with TLS and an authentication when they are sensitive
- a pod of a primary user-defined network cannot reach the services of the default network (the Kubernetes API and the DNS
  excepted): it cannot push its metrics to a stack (remote write, OTLP), the metrics have to be scraped
- the namespaces that only use **secondary** networks (Localnet, secondary user-defined network) keep the default pod network as
  primary network: nothing specific is required

### Access to the metrics

| Component      | Service                 | Port           |
| -------------- | ----------------------- | -------------- |
| Prometheus     | `<stack>-prometheus`    | `9090` (web)   |
| Alertmanager   | `<stack>-alertmanager`  | `9093` (web)   |
| Thanos Querier | `thanos-querier-<name>` | `10902` (http) |

These services have no authentication. Inside the cluster, use them as a Prometheus data source (Perses dashboards of the operator,
Grafana) and protect them with network policies of the `project` sub-chart. The `routes` block publishes a service outside of the
cluster: every client able to reach the router can then read the metrics and use the administration API, restrict the clients
(`haproxy.router.openshift.io/ip_allowlist` annotation) or prefer `oc port-forward`.

### Console plugins

A `UIPlugin` is a cluster-scoped resource. The operator accepts one plugin per type, with a fixed name, deploys the plugin in its
own namespace and enables it in the console configuration (`spec.plugins` of `consoles.operator.openshift.io/cluster`):

| Type                   | Name of the UIPlugin    | Console plugin                         | Console pages                                            | Support level (OpenShift 4.22, operator 1.5) |
| ---------------------- | ----------------------- | -------------------------------------- | -------------------------------------------------------- | -------------------------------------------- |
| `Monitoring`           | `monitoring`            | `monitoring-console-plugin`            | Dashboards (Perses), incidents, ACM alerting             | General availability                         |
| `Logging`              | `logging`               | `logging-view-plugin`                  | Observe > Logs, logs tabs of the workloads               | General availability                         |
| `DistributedTracing`   | `distributed-tracing`   | `distributed-tracing-console-plugin`   | Observe > Traces                                         | General availability                         |
| `TroubleshootingPanel` | `troubleshooting-panel` | `troubleshooting-panel-console-plugin` | Troubleshooting panel of the alerts (`korrel8r` service) | General availability                         |
| `Dashboards`           | `dashboards`            | `console-dashboards-plugin`            | Other Prometheus data sources for the console dashboards | Developer preview                            |

The chart names the plugin after its type: leave `name` empty. Every plugin is a cluster singleton (ADR-0002): declare it in one
Application or Helm release only. When the console configuration is managed by
[cluster-console](https://helm-repository.readthedocs.io/en/latest/charts/cluster-console) with a non empty `console.plugins` list,
add the console plugins above to that list, otherwise each sync of `cluster-console` disables them.

The specification is rendered as is (`spec.type` is set from `type`):

| Type                   | Fields of the spec                                                                                                                                                             |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| every type             | `deployment.nodeSelector`, `deployment.tolerations`: placement of the plugin pods                                                                                              |
| `Monitoring`           | `monitoring.perses.enabled`, `monitoring.incidents.enabled`, `monitoring.clusterHealthAnalyzer.enabled`, `monitoring.acm` (`enabled`, `alertmanager.url`, `thanosQuerier.url`) |
| `Logging`              | `logging.lokiStack` (`name`, `namespace`), `logging.logsLimit`, `logging.timeout`, `logging.schema`, `logging.showTimezoneSelector`                                            |
| `DistributedTracing`   | `distributedTracing.timeout`                                                                                                                                                   |
| `TroubleshootingPanel` | `troubleshootingPanel.timeout`, `troubleshootingPanel.enableAgentNavigation`                                                                                                   |

### Perses dashboards

The Perses dashboards are displayed in **Observe > Dashboards (Perses)** once the `Monitoring` plugin runs with
`monitoring.perses.enabled: true`: the operator then deploys Perses and reconciles the `PersesDashboard`, `PersesDatasource`
(namespaced) and `PersesGlobalDatasource` (cluster-scoped) resources of the `perses.dev/v1alpha2` API. A user only sees the
dashboards of the namespaces where a role lets them read these resources: the operator creates the cluster roles
`persesdashboard-viewer-role`, `persesdashboard-editor-role`, `persesdatasource-viewer-role`, `persesdatasource-editor-role`,
`persesglobaldatasource-viewer-role` and `persesglobaldatasource-editor-role`, to bind in the namespaces of the users (for
example with the RBAC of the [project](https://helm-repository.readthedocs.io/en/latest/charts/project) chart).

A data source of a stack points to its Thanos Querier (`http://thanos-querier-<name>.<namespace>.svc:10902`) or to its
Prometheus (`http://<stack>-prometheus.<namespace>.svc:9090`). The specification of a dashboard can be exported from the Perses
interface, or converted from a Grafana dashboard with `percli`.

### Observability installer

The `ObservabilityInstaller` resource is a **Technology Preview** feature of the operator. With release 1.5, its only capability
is `tracing`: the operator installs the Tempo and OpenTelemetry operators (unless `operators.install: false`), and deploys a
`TempoStack` on the object storage of `storage.objectStorage` (`s3`, `s3STS`, `s3CCO`, `azure`, `azureWIF`, `gcs` or `gcsWIF`)
and an `OpenTelemetryCollector`. The credentials of the storage come from a secret, that the `secrets` block can create. Set
`operators.install: false` when another tool already installs the Tempo and OpenTelemetry operators.

## What the chart renders

Every block is switched off by default. The `annotations` map of an item is merged over the default ArgoCD sync-wave of the
resource, so `argocd.argoproj.io/sync-wave` and `argocd.argoproj.io/sync-options` can be overridden.

| Block                                                               | Kind                                                      | API version                           | Scope              | Sync-wave  |
| ------------------------------------------------------------------- | --------------------------------------------------------- | ------------------------------------- | ------------------ | ---------- |
| `operatorNamespace`                                                 | `Namespace` (kept on uninstall)                           | `v1`                                  | cluster            | `-10`      |
| `secrets`                                                           | `Secret` or `ExternalSecret`                              | `v1`, `external-secrets.io/v1`        | namespace          | `1`        |
| `monitoringStacks` (`clusterMonitoringView`, `monitoredNamespaces`) | `ClusterRoleBinding`, `RoleBinding`                       | `rbac.authorization.k8s.io/v1`        | cluster, namespace | `1`        |
| `monitoringStacks`                                                  | `MonitoringStack`                                         | `monitoring.rhobs/v1alpha1`           | namespace          | `15`       |
| `networkPolicies`                                                   | `NetworkPolicy`                                           | `networking.k8s.io/v1`                | namespace          | `15`       |
| `uiPlugins`                                                         | `UIPlugin`                                                | `observability.openshift.io/v1alpha1` | cluster            | `15`       |
| `observabilityInstallers`                                           | `ObservabilityInstaller`                                  | `observability.openshift.io/v1alpha1` | namespace          | `15`       |
| `routes`                                                            | `Route`                                                   | `route.openshift.io/v1`               | namespace          | `20`       |
| `thanosQueriers`                                                    | `ThanosQuerier`                                           | `monitoring.rhobs/v1alpha1`           | namespace          | `30`       |
| `serviceMonitors`, `podMonitors`, `probes`, `prometheusRules`       | `ServiceMonitor`, `PodMonitor`, `Probe`, `PrometheusRule` | `monitoring.rhobs/v1`                 | namespace          | `30`       |
| `scrapeConfigs`, `alertmanagerConfigs`                              | `ScrapeConfig`, `AlertmanagerConfig`                      | `monitoring.rhobs/v1alpha1`           | namespace          | `30`       |
| `persesDatasources`, `persesDashboards`                             | `PersesDatasource`, `PersesDashboard`                     | `perses.dev/v1alpha2`                 | namespace          | `30`       |
| `persesGlobalDatasources`                                           | `PersesGlobalDatasource`                                  | `perses.dev/v1alpha2`                 | cluster            | `30`       |
| `project`                                                           | namespace of the stacks (project sub-chart)               |                                       | cluster            | `-10`      |
| `operator`                                                          | `Subscription`, `OperatorGroup` (operator sub-chart)      | `operators.coreos.com/v1alpha1`, `v1` | namespace          | `-5`, `-6` |

The `monitoringStacks`, `thanosQueriers`, `uiPlugins` and `observabilityInstallers` blocks also have a `hooked` switch, which renders
their resources as Helm hooks (post-install, post-upgrade) and ArgoCD `PostSync` hooks.

## Deploy this helm chart on openshift

### 1. Connect to your Openshift cluster

```bash
oc login -t <token> <cluster-url>
```

### 2. Install the repository

```bash
helm repo add startx https://helm-repository.readthedocs.io/en/latest/repos/stable/
```

### 3. Get information about this chart

```bash
helm show chart startx/cluster-coo
```

### 4. Install this chart

```bash
# base configuration running default configuration
helm install cluster-coo startx/cluster-coo
```

#### Full deployment with operator and project

Helm cannot create a custom resource before its API exists: install the namespaces and the operator first, approve its
InstallPlan (the subscription uses `installPlanApproval: Manual`), then enable a stack and the monitoring of a workload.

```bash
# 1. namespaces and operator
helm install cluster-coo startx/cluster-coo \
  --set project.enabled=true \
  --set operatorNamespace.enabled=true \
  --set operator.enabled=true
oc -n openshift-cluster-observability-operator get installplan
oc -n openshift-cluster-observability-operator patch installplan <name> --type merge -p '{"spec":{"approved":true}}'

# 2. stack, scrape configuration and alert of the my-app workload, once the operator is running
cat > my-coo.yaml <<EOF
monitoringStacks:
  enabled: true
  list:
    - name: apps
      spec:
        retention: 7d
        namespaceSelector:
          matchExpressions:
            - key: kubernetes.io/metadata.name
              operator: In
              values:
                - default-coo
                - my-app
        prometheusConfig:
          persistentVolumeClaim:
            resources:
              requests:
                storage: 20Gi
serviceMonitors:
  enabled: true
  list:
    - name: my-app
      namespace: my-app
      stack: apps
      spec:
        selector:
          matchLabels:
            app.kubernetes.io/name: my-app
        endpoints:
          - port: metrics
            interval: 30s
prometheusRules:
  enabled: true
  list:
    - name: my-app
      namespace: my-app
      stack: apps
      spec:
        groups:
          - name: my-app
            rules:
              - alert: MyAppDown
                expr: up{job="my-app"} == 0
                for: 5m
                labels:
                  severity: critical
EOF
helm upgrade cluster-coo startx/cluster-coo -f my-coo.yaml \
  --set project.enabled=true \
  --set operatorNamespace.enabled=true \
  --set operator.enabled=true
```

Check the targets of the stack with `oc -n default-coo port-forward svc/apps-prometheus 9090` and
`http://localhost:9090/targets`.

#### Workload of a user-defined network

The values are the same as for a standard namespace. Only the workload changes: its pod template carries the
`k8s.ovn.org/open-default-ports` annotation (see [Workloads attached to a user-defined network](#workloads-attached-to-a-user-defined-network)).
A `PodMonitor` scrapes the pods directly:

```yaml
podMonitors:
  enabled: true
  list:
    - name: my-udn-app
      namespace: my-udn-app
      stack: apps
      spec:
        selector:
          matchLabels:
            app.kubernetes.io/name: my-udn-app
        podMetricsEndpoints:
          - port: metrics
            interval: 30s
```

#### Metrics of the platform monitoring

The CPU, memory and state metrics of the pods (`container_*`, `kube_*`) are collected by the platform monitoring of OpenShift. A
stack reads the ones it needs from the federation endpoint of the platform Prometheus: `clusterMonitoringView: true` grants the
access, and a `ServiceMonitor` selecting the Prometheus service of the stack itself is relabeled to the platform Prometheus:

```yaml
monitoringStacks:
  enabled: true
  list:
    - name: apps
      clusterMonitoringView: true
serviceMonitors:
  enabled: true
  list:
    - name: federate-platform
      stack: apps
      spec:
        selector:
          matchLabels:
            app.kubernetes.io/managed-by: observability-operator
            app.kubernetes.io/name: apps-prometheus
        endpoints:
          - port: web
            scheme: https
            path: /federate
            interval: 30s
            honorLabels: true
            params:
              'match[]':
                - '{__name__=~"container_cpu_usage_seconds_total|container_memory_working_set_bytes", namespace="my-app"}'
                - '{__name__=~"kube_pod_.*", namespace="my-app"}'
            relabelings:
              - action: replace
                targetLabel: __address__
                replacement: prometheus-k8s.openshift-monitoring.svc:9091
              - action: labeldrop
                regex: pod|namespace|service|endpoint|container
            bearerTokenFile: /var/run/secrets/kubernetes.io/serviceaccount/token
            tlsConfig:
              serverName: prometheus-k8s.openshift-monitoring.svc
              ca:
                configMap:
                  name: openshift-service-ca.crt
                  key: service-ca.crt
```

Only federate the metrics you need: the request is evaluated by the platform Prometheus at every scrape.

#### Console plugins and Perses dashboards

The monitoring plugin with the Perses dashboards and the incident detection, the logging plugin reading the `logging-loki`
LokiStack, a data source on the Thanos Querier of the stacks and a dashboard of the `my-app` namespace:

```yaml
uiPlugins:
  enabled: true
  list:
    - type: Monitoring
      spec:
        monitoring:
          perses:
            enabled: true
          incidents:
            enabled: true
    - type: Logging
      spec:
        logging:
          lokiStack:
            name: logging-loki
            namespace: openshift-logging
thanosQueriers:
  enabled: true
  list:
    - name: default
      spec:
        selector: {}
persesDatasources:
  enabled: true
  list:
    - name: apps-thanos
      namespace: my-app
      spec:
        config:
          display:
            name: Application stacks
          default: true
          plugin:
            kind: PrometheusDatasource
            spec:
              proxy:
                kind: HTTPProxy
                spec:
                  url: http://thanos-querier-default.default-coo.svc:10902
persesDashboards:
  enabled: true
  list:
    - name: my-app
      namespace: my-app
      spec:
        config:
          display:
            name: My application
          duration: 1h
          panels:
            up:
              kind: Panel
              spec:
                display:
                  name: Targets up
                plugin:
                  kind: TimeSeriesChart
                  spec: {}
                queries:
                  - kind: TimeSeriesQuery
                    spec:
                      plugin:
                        kind: PrometheusTimeSeriesQuery
                        spec:
                          query: sum(up{namespace="my-app"})
          layouts:
            - kind: Grid
              spec:
                items:
                  - x: 0
                    y: 0
                    width: 12
                    height: 8
                    content:
                      $ref: "#/spec/panels/up"
```

## Default values

The default values keep every feature disabled and render nothing: the stacks, the monitored workloads, the console plugins and
the dashboards are specific to each cluster and must be provided in a values file.

- No stack, no scrape configuration, no console plugin and no dashboard are created
- The operator subscription and namespaces are managed separately via the `operator` and `project` sub-charts and the
  `operatorNamespace` block (all disabled by default)
- The `operator` block subscribes to the `cluster-observability-operator` package of `redhat-operators`, channel `stable`,
  version `v1.5.5`, with a manual approval of the InstallPlans

## Values files

Example values files shipped with the chart, to use with `helm install -f <file>` :

- **startx** : one `startx` stack on the infra nodes (two Prometheus replicas with a 20Gi volume, seven days of retention, Alertmanager) monitoring the namespaces labelled `monitoring.rhobs/stack: startx`, operator on the infra nodes, every other block disabled (see [values-startx.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-coo/values-startx.yaml))
- **startx_noinfra** : same deployment without infra nodes placement (see [values-startx_noinfra.yaml](https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-coo/values-startx_noinfra.yaml))
- `examples/argocd/` : 5 example manifest(s) (see [Deploy with ArgoCD](#deploy-with-argocd))

```bash
helm install cluster-coo startx/cluster-coo -f https://raw.githubusercontent.com/startxfr/helm-repository/master/charts/cluster-coo/values-startx.yaml
```

## Values dictionary

### context values dictionary

| Key                 | Default       | Description                                           |
| ------------------- | ------------- | ----------------------------------------------------- |
| context.scope       | `myscope`     | Name of the global scope for this application         |
| context.cluster     | `default`     | Name of the cluster running this application          |
| context.environment | `myenv`       | Name of the environment (dev, factory, preprod, prod) |
| context.component   | `mycomponent` | Component name of this application                    |
| context.app         | `default-coo` | Application name                                      |
| context.version     | `1.5.5`       | Version name of this application                      |

### externalSecretDefaults values dictionary

| Key                                        | Default                  | Description                                                                        |
| ------------------------------------------ | ------------------------ | ---------------------------------------------------------------------------------- |
| externalSecretDefaults.apiVersion          | `external-secrets.io/v1` | API version of the ExternalSecret CRD                                              |
| externalSecretDefaults.refreshInterval     | `1h`                     | How often the Secret is refreshed from the external store                          |
| externalSecretDefaults.secretStoreRef.name | `""`                     | Name of the (Cluster)SecretStore, required as soon as a secret uses externalSecret |
| externalSecretDefaults.secretStoreRef.kind | `ClusterSecretStore`     | Kind of the store (`ClusterSecretStore` or `SecretStore`)                          |

### operatorNamespace values dictionary

| Key                       | Default                                    | Description                                                                        |
| ------------------------- | ------------------------------------------ | ---------------------------------------------------------------------------------- |
| operatorNamespace.enabled | `false`                                    | Enable the creation of the operator namespace (sync-wave `-10`, kept on uninstall) |
| operatorNamespace.name    | `openshift-cluster-observability-operator` | Name of the operator namespace (must match `operator.subscription.namespace`)      |

### monitoringStacks values dictionary

| Key                                                | Default                          | Description                                                                                                      |
| -------------------------------------------------- | -------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| monitoringStacks.enabled                           | `false`                          | Enable the creation of the `MonitoringStack` resources (sync-wave `15`)                                          |
| monitoringStacks.hooked                            | `false`                          | Activate the resources as helm hooks                                                                             |
| monitoringStacks.list                              | `[]`                             | List of stacks                                                                                                   |
| monitoringStacks.list[].name                       |                                  | Name of the stack (required), prefix of the objects created by the operator                                      |
| monitoringStacks.list[].namespace                  | project name                     | Namespace of the stack (a namespace of the default pod network)                                                  |
| monitoringStacks.list[].labels                     | `{}`                             | Additional labels (matched by the selector of a `ThanosQuerier`)                                                 |
| monitoringStacks.list[].clusterMonitoringView      | `false`                          | Bind the `cluster-monitoring-view` cluster role to the Prometheus service account of the stack (federation)      |
| monitoringStacks.list[].monitoredNamespaces        | `[]`                             | Namespaces where the cluster role of the stack is bound with a `RoleBinding` (used with `NoClusterRoleBindings`) |
| monitoringStacks.list[].spec                       | `{}`                             | Specification of the stack, rendered as is                                                                       |
| ...spec.resourceSelector                           | `monitoring.rhobs/stack: <name>` | Label selector of the resources read by the stack (`{}`: every resource)                                         |
| ...spec.namespaceSelector                          | namespace of the stack           | Label selector of the namespaces where the resources are read (`{}`: every namespace)                            |
| ...spec.createClusterRoleBindings                  | `CreateClusterRoleBindings`      | `NoClusterRoleBindings` keeps the discovery to the `monitoredNamespaces`                                         |
| ...spec.logLevel                                   | `info`                           | Log level (`debug`, `info`, `warn`, `error`)                                                                     |
| ...spec.retention                                  | `120h`                           | Retention of the metrics                                                                                         |
| ...spec.retentionSize                              | unlimited                        | Maximum size of the data                                                                                         |
| ...spec.resources                                  |                                  | Resources of the Prometheus container                                                                            |
| ...spec.nodeSelector, tolerations                  |                                  | Placement of the Prometheus and Alertmanager pods                                                                |
| ...spec.prometheusConfig.replicas                  | `2`                              | Number of Prometheus pods                                                                                        |
| ...spec.prometheusConfig.scrapeInterval            |                                  | Default interval between two scrapes                                                                             |
| ...spec.prometheusConfig.externalLabels            |                                  | Labels added to the metrics and alerts leaving this Prometheus                                                   |
| ...spec.prometheusConfig.persistentVolumeClaim     |                                  | Persistent volume of each Prometheus pod                                                                         |
| ...spec.prometheusConfig.remoteWrite               |                                  | Remote write endpoints                                                                                           |
| ...spec.prometheusConfig.enableRemoteWriteReceiver | `false`                          | Accept metrics pushed with the remote write protocol                                                             |
| ...spec.prometheusConfig.enableOtlpHttpReceiver    | `false`                          | Accept metrics pushed with OTLP over HTTP                                                                        |
| ...spec.prometheusConfig.webTLSConfig              |                                  | Serve the Prometheus web interface with TLS                                                                      |
| ...spec.alertmanagerConfig.disabled                | `false`                          | Do not deploy Alertmanager                                                                                       |
| ...spec.alertmanagerConfig.replicas                | `2`                              | Number of Alertmanager pods                                                                                      |

### thanosQueriers values dictionary

| Key                             | Default                  | Description                                                           |
| ------------------------------- | ------------------------ | --------------------------------------------------------------------- |
| thanosQueriers.enabled          | `false`                  | Enable the creation of the `ThanosQuerier` resources (sync-wave `30`) |
| thanosQueriers.hooked           | `false`                  | Activate the resources as helm hooks                                  |
| thanosQueriers.list             | `[]`                     | List of queriers                                                      |
| thanosQueriers.list[].name      |                          | Name of the querier (required)                                        |
| thanosQueriers.list[].namespace | project name             | Namespace of the querier                                              |
| thanosQueriers.list[].labels    | `{}`                     | Additional labels                                                     |
| thanosQueriers.list[].spec      |                          | Specification, rendered as is (required)                              |
| ...spec.selector                |                          | Label selector of the queried stacks (required, `{}`: every stack)    |
| ...spec.namespaceSelector       | namespace of the querier | Namespaces of the queried stacks (`matchNames` or `any: true`)        |
| ...spec.replicaLabels           |                          | Additional replica labels                                             |

### Scrape, rules and alert routing values dictionary

The `serviceMonitors`, `podMonitors`, `scrapeConfigs`, `probes`, `prometheusRules` and `alertmanagerConfigs` blocks share the same
keys, relative to the block (sync-wave `30`):

| Key              | Default      | Description                                                                      |
| ---------------- | ------------ | -------------------------------------------------------------------------------- |
| enabled          | `false`      | Enable the creation of the resources of the block                                |
| list             | `[]`         | List of resources                                                                |
| list[].name      |              | Name of the resource (required)                                                  |
| list[].namespace | project name | Namespace of the resource (must be selected by the stack)                        |
| list[].stack     |              | Name of the stack reading the resource (sets the `monitoring.rhobs/stack` label) |
| list[].labels    | `{}`         | Additional labels                                                                |
| list[].spec      |              | Specification, rendered as is (required)                                         |

| Block               | Kind                 | API version                 |
| ------------------- | -------------------- | --------------------------- |
| serviceMonitors     | `ServiceMonitor`     | `monitoring.rhobs/v1`       |
| podMonitors         | `PodMonitor`         | `monitoring.rhobs/v1`       |
| scrapeConfigs       | `ScrapeConfig`       | `monitoring.rhobs/v1alpha1` |
| probes              | `Probe`              | `monitoring.rhobs/v1`       |
| prometheusRules     | `PrometheusRule`     | `monitoring.rhobs/v1`       |
| alertmanagerConfigs | `AlertmanagerConfig` | `monitoring.rhobs/v1alpha1` |

A `Probe` checks its targets through a prober exporter (the blackbox exporter, deployed by the user): `spec.prober.url` is the
address of the exporter, `spec.module` its module and `spec.targets` the static addresses, routes or ingresses to check.

### uiPlugins values dictionary

| Key                          | Default          | Description                                                                                                        |
| ---------------------------- | ---------------- | ------------------------------------------------------------------------------------------------------------------ |
| uiPlugins.enabled            | `false`          | Enable the creation of the `UIPlugin` resources (cluster-scoped, sync-wave `15`)                                   |
| uiPlugins.hooked             | `false`          | Activate the resources as helm hooks                                                                               |
| uiPlugins.list               | `[]`             | List of console plugins, one per type                                                                              |
| uiPlugins.list[].type        |                  | Type of the plugin (required): `Monitoring`, `Logging`, `DistributedTracing`, `TroubleshootingPanel`, `Dashboards` |
| uiPlugins.list[].name        | name of the type | Name of the plugin: the chart uses the name required by the operator and refuses another one for a known type      |
| uiPlugins.list[].labels      | `{}`             | Additional labels                                                                                                  |
| uiPlugins.list[].annotations | `{}`             | Additional annotations, merged over the default sync-wave                                                          |
| uiPlugins.list[].spec        | `{}`             | Specification, rendered as is, `type` excepted (see [Console plugins](#console-plugins))                           |

### Perses values dictionary

The `persesDatasources`, `persesGlobalDatasources` and `persesDashboards` blocks share the same keys, relative to the block
(sync-wave `30`, API version `perses.dev/v1alpha2`):

| Key              | Default      | Description                                                                       |
| ---------------- | ------------ | --------------------------------------------------------------------------------- |
| enabled          | `false`      | Enable the creation of the resources of the block                                 |
| list             | `[]`         | List of resources                                                                 |
| list[].name      |              | Name of the resource (required)                                                   |
| list[].namespace | project name | Namespace of the resource (not used by `persesGlobalDatasources`, cluster-scoped) |
| list[].labels    | `{}`         | Additional labels                                                                 |
| list[].spec      |              | Specification, rendered as is (required)                                          |

### observabilityInstallers values dictionary

| Key                                                | Default      | Description                                                                                        |
| -------------------------------------------------- | ------------ | -------------------------------------------------------------------------------------------------- |
| observabilityInstallers.enabled                    | `false`      | Enable the creation of the `ObservabilityInstaller` resources (Technology Preview, sync-wave `15`) |
| observabilityInstallers.hooked                     | `false`      | Activate the resources as helm hooks                                                               |
| observabilityInstallers.list                       | `[]`         | List of installers                                                                                 |
| observabilityInstallers.list[].name                |              | Name of the installer (required)                                                                   |
| observabilityInstallers.list[].namespace           | project name | Namespace of the installer and of the instances it deploys                                         |
| observabilityInstallers.list[].labels              | `{}`         | Additional labels                                                                                  |
| observabilityInstallers.list[].spec                |              | Specification, rendered as is (required)                                                           |
| ...spec.capabilities.tracing.enabled               |              | Deploy the tracing instances (`TempoStack`, `OpenTelemetryCollector`)                              |
| ...spec.capabilities.tracing.operators.install     |              | Install the Tempo and OpenTelemetry operators                                                      |
| ...spec.capabilities.tracing.storage.objectStorage |              | Object storage of the traces and its credentials                                                   |

### networkPolicies, routes and secrets values dictionary

| Key                               | Default            | Description                                                                                 |
| --------------------------------- | ------------------ | ------------------------------------------------------------------------------------------- |
| networkPolicies.enabled           | `false`            | Enable the creation of the `NetworkPolicy` resources (sync-wave `15`)                       |
| networkPolicies.list              | `[]`               | List of policies: `name` and `namespace` (required), `labels`, `spec` (rendered as is)      |
| routes.enabled                    | `false`            | Enable the creation of the `Route` resources (sync-wave `20`)                               |
| routes.list                       | `[]`               | List of routes                                                                              |
| routes.list[].name                |                    | Name of the route (required)                                                                |
| routes.list[].namespace           | project name       | Namespace of the route and of its service                                                   |
| routes.list[].labels, annotations | `{}`               | Additional labels and annotations                                                           |
| routes.list[].service             |                    | Name of the exposed service (required)                                                      |
| routes.list[].port                | `web`              | Port of the service (`web`, or `http` for Thanos Querier)                                   |
| routes.list[].host                | generated          | Hostname of the route                                                                       |
| routes.list[].termination         | `edge`             | TLS termination (`edge`, `reencrypt`, `passthrough`)                                        |
| routes.list[].tls                 | `{}`               | Additional fields of the tls block (`insecureEdgeTerminationPolicy` defaults to `Redirect`) |
| secrets.enabled                   | `false`            | Enable the creation of the secrets (sync-wave `1`)                                          |
| secrets.list                      | `[]`               | List of secrets                                                                             |
| secrets.list[].name               |                    | Name of the secret (required)                                                               |
| secrets.list[].namespace          | project name       | Namespace of the secret                                                                     |
| secrets.list[].type               | `Opaque`           | Type of the secret                                                                          |
| secrets.list[].labels             | `{}`               | Additional labels                                                                           |
| secrets.list[].data               |                    | Key/value pairs rendered as `stringData` (required without `externalSecret`)                |
| secrets.list[].externalSecret     | `{enabled: false}` | Source the secret from an external store (see [External secrets](#external-secrets))        |

### project values dictionary

| Key                          | Default                                                         | Description                                                  |
| ---------------------------- | --------------------------------------------------------------- | ------------------------------------------------------------ |
| project.enabled              | `false`                                                         | Enable the project sub-chart (namespace of the stacks)       |
| project.project.name         | `default-coo`                                                   | Namespace of the stacks, attached to the default pod network |
| project.project.display_name | `Cluster Observability`                                         | Display name of the namespace                                |
| project.project.description  | `Cluster Observability Operator resources configured by STARTX` | Description of the namespace                                 |

### operator values dictionary

| Key                                                | Default                                    | Description                                                                                                               |
| -------------------------------------------------- | ------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------- |
| operator.enabled                                   | `false`                                    | Enable the operator sub-chart (subscription and operator group)                                                           |
| operator.subscription.name                         | `cluster-observability-operator`           | Name of the Subscription and of the package                                                                               |
| operator.subscription.namespace                    | `openshift-cluster-observability-operator` | Namespace of the operator                                                                                                 |
| operator.subscription.version                      | `v1.5.5`                                   | Version of the operator (used with `csv` for startingCSV)                                                                 |
| operator.subscription.operator.channel             | `stable`                                   | Channel of the subscription (`stable` follows the version validated for the OpenShift release, `fast` the latest version) |
| operator.subscription.operator.installPlanApproval | `Manual`                                   | Approval mode of the InstallPlans                                                                                         |
| operator.subscription.operator.source.name         | `redhat-operators`                         | Catalog source of the operator                                                                                            |
| operator.subscription.operator.config.infra        | `false`                                    | Run the operator on infra nodes                                                                                           |
| operator.operatorGroup.enabled                     | `true`                                     | Create the OperatorGroup of the namespace                                                                                 |
| operator.operatorGroup.target                      | `all-ns`                                   | OperatorGroup without target namespace (only install mode supported by the operator)                                      |
| operator.operatorGroup.providedAPIs                | the 21 APIs of the operator 1.5            | APIs provided by the operator (`olm.providedAPIs` annotation of the OperatorGroup)                                        |

## Procedures

### Migration from cluster-prometheus

`cluster-coo` renders the same resources as `cluster-prometheus` with the same values: only the name of the chart and the
defaults of the names change (`context.app` `default-coo`, project `default-coo`), and the `OperatorGroup` declares every API of
the operator (`providedAPIs`). Both charts install the same operator: never deploy the `operator` block of the two charts on the
same cluster.

1. Keep the namespace of the existing stacks: set `project.project.name` to the namespace used by `cluster-prometheus`
   (`default-prometheus` by default), or set the `namespace` of each item. A stack moved to another namespace starts with an
   empty volume.
2. Replace the dependency `cluster-prometheus` by `cluster-coo` in the umbrella charts, and rename the top-level key of their
   values files (`cluster-prometheus:` becomes `cluster-coo:`).
3. With ArgoCD, change the chart of the Applications without deleting them, or delete the old Applications without cascade
   (`argocd app delete --cascade=false`) before creating the new ones: a cascade deletion removes the Subscription, the stacks
   and their volumes. The resources keep their names: the new Applications adopt them.

## Deploy with ArgoCD

### Deploy via ArgoCD Application

Deploy `cluster-coo` using three dedicated ArgoCD Applications - one per concern - all sharing the same AppProject:

```bash
git clone https://gitlab.com/startx1/helm.git
cd helm-repository/charts/cluster-coo/examples/argocd/
oc apply -k .
```

| Application            | Wave   | Enabled flags                                                                  | Destination                                |
| ---------------------- | ------ | ------------------------------------------------------------------------------ | ------------------------------------------ |
| `cluster-coo-project`  | `"1"`  | `project.enabled: true`, `operatorNamespace.enabled: true`, all others `false` | `default-coo`                              |
| `cluster-coo-operator` | `"5"`  | `operator.enabled: true`, all others `false`                                   | `openshift-cluster-observability-operator` |
| `cluster-coo-app`      | `"10"` | `monitoringStacks.enabled: true`, all others `false`                           | `default-coo`                              |

The automated sync policy ensures ArgoCD reconciles each concern independently whenever the chart or values drift from the desired state.
The `cluster-coo-app` Application only creates the `startx` stack: the scrape configuration of the workloads, the console
plugins and the dashboards are specific to each cluster, add `serviceMonitors`, `podMonitors`, `probes`, `prometheusRules`,
`alertmanagerConfigs`, `uiPlugins`, `persesDatasources` or `persesDashboards` to its values and switch them to `enabled: true`.
The AppProject already allows the cluster-scoped `UIPlugin` and `PersesGlobalDatasource` kinds. The Subscription uses
`installPlanApproval: Manual`: the `cluster-coo-app` Application stays out of sync until the InstallPlan of the operator is
approved (`SkipDryRunOnMissingResource=true` lets the sync start before the `monitoring.rhobs` APIs exist).

The examples pull the chart with `targetRevision: 21.3.x`: pin an exact version in production (ADR-0004).

## External secrets

The secrets of the `secrets` block (credentials of a remote write, of an alert receiver or of a scrape, web TLS certificates,
object storage of an observability installer) can come from an external store (Vault, AWS Secrets Manager...) through the
[External Secrets Operator](https://external-secrets.io) instead of the chart values. With `externalSecret.enabled: true`, the
chart renders an `ExternalSecret` producing the Secret of the same name, namespace and type, so the resource referencing it is
unchanged. Without `externalSecret`, the chart renders the Secret from `data`. Never commit a real credential in a values file.

```yaml
externalSecretDefaults:
  secretStoreRef:
    name: vault-backend
    kind: ClusterSecretStore
secrets:
  enabled: true
  list:
    - name: remote-write
      externalSecret:
        enabled: true
        remoteRefs:
          username:
            key: ocp/coo/remote-write
            property: username
          password:
            key: ocp/coo/remote-write
            property: password
monitoringStacks:
  enabled: true
  list:
    - name: apps
      spec:
        prometheusConfig:
          remoteWrite:
            - url: https://metrics.example.com/api/v1/write
              basicAuth:
                username:
                  name: remote-write
                  key: username
                password:
                  name: remote-write
                  key: password
```

An `externalSecret` block accepts `secretStoreRef` and `refreshInterval` (defaults: `externalSecretDefaults`),
`remoteRefs` (map of secret key to ESO `remoteRef`) and the raw ESO fields `data`, `dataFrom` and `template`.
Rendering fails when no store is set or when no key source is provided.

## History

| Release  | Date       | Description            |
| -------- | ---------- | ---------------------- |
| 21.3.418 | 2026-11-30 | Initial chart creation |
| 21.3.423 | 2026-12-01 | publish stable update for the full repository |
| 21.3.425 | 2026-12-01 | publish stable update for the full repository |
| 21.3.467 | 2026-12-11 | Align all charts to v21.3.467 |
| 21.3.470 | 2026-12-11 | Rebuild every chart for v21.3.470, no content change |
| 21.3.501 | 2026-12-16 | Align every chart on the repository release 21.3.501 |
