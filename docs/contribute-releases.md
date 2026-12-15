# Release convention

The version scheme is decided in [ADR-0014](adr/0014-version-scheme-and-release-lines.md).

- **MAJOR** version is the **OpenShift release** (ex: chart version 21.x.x is for OCP 4.21, 22.x.x for OCP 4.22). From OpenShift 5 the
  MAJOR is 100 x the OpenShift major + the OpenShift minor: 500 for OpenShift 5.0, 501 for 5.1, 600 for 6.0. The order of the versions stays
  the semver order (`21 < 22 < 500`).
- **MINOR** version is the **compatibility wave** inside a line: a breaking change or a realignment of the operator channels. At the opening
  of a line it starts at the OpenShift z-stream of the moment (the habit of the previous lines, see ADR-0014).
- **PATCH** version is the atomic change: one chart, or one class of charts, released alone.
- PRE-RELEASE version for bug, security and functionals updates, backwards compatible for continuous delivery (ex: 21.3.23-beta).

Only MAJOR, MINOR and PATCH are mandatory for naming a chart release.

## Release lines

Several lines can be published at the same time. The newest line is built on the `devel` branch; an older line that is still maintained
(security fixes only) has its own branches `devel-<N>`, `master-<N>` and `stable-<N>` and its own `release-<N>` repository. A consumer
pins a `release-<N>` repository and a `MAJOR.MINOR.x` range. Moving from one line to the next is a decision of the consumer.

`kubeVersion` of a chart is a minimum and never a maximum (ADR-0014): a newer Kubernetes does not refuse a chart of an older line. The only
check made is the render of a chart bounded above with `helm template --kube-version` (Helm 3.19), which is refused; an upgrade on a cluster was not tested.

## Release rules

- A new MAJOR is a new line, opened for an OpenShift release.
- A new MINOR is a compatibility wave, released by rounds in dependency order (ADR-0006).
- A PATCH is defined by a technical issue related to a chart.
- A pre-release is part of the life of a major or minor release and stays on the `devel` repository.

## Examples

The version numbers below are invented to show the form; they are not releases.

- new line : `30.7.0` (the first version of a line starts at the OpenShift z-stream of the moment)
- compatibility wave : `30.7.0` to `30.8.0`
- patch release : `30.8.0` to `30.8.3`
- pre-release : `30.8.4` to `30.8.5-alpha`
- build release : `30.8.6+20210813144700` or `30.8.6-alpha+20210813144700`
