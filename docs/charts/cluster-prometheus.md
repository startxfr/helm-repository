# ![cluster-prometheus](https://helm-repository.readthedocs.io/en/latest/img/cluster-prometheus.svg "Cluster Chart : Prometheus") Cluster Chart : Prometheus (deprecated)

**This chart is deprecated and replaced by the [cluster-coo](cluster-coo.md) chart.**

`cluster-prometheus` configured the Cluster Observability Operator and its monitoring stacks. The chart is renamed
[cluster-coo](cluster-coo.md), which renders the same resources with the same values and also manages the other resources
of the operator: console plugins, Perses dashboards, probes and observability installers.

The published `cluster-prometheus` packages remain in the repository and receive no further update. Do not use them for a
new deployment.

## Moving to cluster-coo

The values of `cluster-prometheus` are valid for `cluster-coo`. Only the defaults of the names change: keep the namespace of
the existing stacks with `project.project.name: default-prometheus` (or the namespace you used), replace the dependency
`cluster-prometheus` by `cluster-coo` in your umbrella charts and rename the top-level key of their values files. With ArgoCD,
delete the old Applications without cascade before creating the new ones, so that the Subscription and the stacks are kept.
The procedure is described in the [cluster-coo](cluster-coo.md#migration-from-cluster-prometheus) documentation.

## History

| Release  | Date       | Description                                                                                                                                                                                                  |
| -------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 21.3.361 | 2026-11-17 | Initial chart creation                                                                                                                                                                                       |
| 21.3.371 | 2026-11-19 | Add Sail, oauthProxy, DSCInitialization, spot machines and annotations support                                                                                                                               |
| 21.3.377 | 2026-11-19 | full repository release: aligned pins, ArgoCD source fix, schemas and docs                                                                                                                                   |
| 21.3.379 | 2026-11-19 | conventions wave: spelling, READMEs, ArgoCD examples and values-app, oauth switch                                                                                                                            |
| 21.3.389 | 2026-11-19 | full repository release: HTTPS dependency URLs, dependency-ordered release, schema guard, docs and examples                                                                                                  |
| 21.3.390 | 2026-11-20 | full repository release: test fix, keepalived README, aligned pins                                                                                                                                           |
| 21.3.392 | 2026-11-21 | full repository release: chaos-pipeline run parameters and authenticated health check, aligned pins                                                                                                          |
| 21.3.397 | 2026-11-21 | stable repository release 21.3.397: all charts aligned, unifai delegation cap documentation                                                                                                                  |
| 21.3.398 | 2026-11-21 | project: dockercfg existingSecret; chaos-pipeline: empty default for scenarios, optional ClusterOperator final check; chaos schemas regenerated                                                              |
| 21.3.410 | 2026-11-22 | full repository release: README conventions (Values files, Deploy with ArgoCD), conventions page                                                                                                             |
| 21.3.412 | 2026-11-22 | full repository release: internal pins on the previous published version (ADR-0006)                                                                                                                          |
| 21.3.416 | 2026-11-23 | stable update: chart fixes (project, cluster-mongo, cluster-oadp, cluster-pipeline, cluster-machine, example-catalog); cluster-dvo accepts the grafana keys next to its historical keys, which keep priority |
| 21.3.418 | 2026-11-23 | commit a stable release of all charts                                                                                                                                                                        |
| -        | 2026-11-30 | Deprecated, replaced by the cluster-coo chart                                                                                                                                                                |
