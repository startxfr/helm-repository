{{/*
Guard of the La Suite numerique root (values-aoa-lasuite.yaml): its variables (application.vars) and its perimeter. It is called at the top of the helm
string of EVERY Application of that file and by the AppProject lasuite (templates/appproject.yaml: any AppProject named lasuite, or with `guard: true`), so
that it also runs when no Application is rendered. It prints nothing and fails the whole render when:
- a variable is not declared below, is not a plain string, holds a character other than printable ASCII (a line break of any kind, including NEL, LS and
  PS, a space or a control character), or holds a quote, a brace or a backslash (those would end the `values: |` block of the helm string and add a key
  such as valuesObject);
- a required variable is empty or is not a valid name, or an optional one is set and is not valid. The values of s3Endpoint, s3SecretName, s3Region and
  bucketPrefix are never printed in an error (an endpoint can carry credentials);
- the platform and the Suite namespaces are not two different, ordinary namespaces (not a namespace of the cluster or of the root, not the operator
  namespace), or one of them is outside the namespaces that the AppProject lasuite allows. An empty namespace in the subject of a RoleBinding means the
  namespace of the binding itself: a ServiceAccount of that name created by a tenant would get the role. The operator namespace is not a variable: it is the
  fixed literal lasuite-operator below, created by an administrator before the first sync (README);
- argocdNamespace is not the namespace of every Application and of the AppProject of the root: the label argocd.argoproj.io/managed-by that it
  gives to the namespaces lets the GitOps operator grant THAT instance its rights there, so it must be the instance that deploys the root;
- the perimeter is not the one of the chart: the list of AppProjects is not exactly one project named lasuite, an Application is not in that project or
  does not deploy to the cluster of the instance, the AppProject carries a key, a source repository, a cluster resource whitelist or a role other than the
  ones frozen in cluster-argocd.lasuiteProject below, or a destination is not in-cluster or is neither an exact namespace outside the reserved ones nor
  a pattern `<name>-*` whose prefix does not cross a reserved namespace, or the operator namespace is not an exact destination. Whoever writes a values file
  or a valuesObject is a values author: freezing these fields here makes an overlay that widens the AppProject fail while the guard runs.
The guard checks the form of the values, not who owns a namespace and not that it exists (README, "Enrolment of the namespaces").
Context: the dict given to tpl, {vars, Values}.
*/}}
{{- define "cluster-argocd.lasuiteProject" -}}
sourceRepos:
  - 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable'
clusterResourceWhitelist:
  - group: ''
    kind: Namespace
  - group: security.openshift.io
    kind: SecurityContextConstraints
  - group: rbac.authorization.k8s.io
    kind: ClusterRole
  - group: rbac.authorization.k8s.io
    kind: ClusterRoleBinding
  - group: apiextensions.k8s.io
    kind: CustomResourceDefinition
  - group: admissionregistration.k8s.io
    kind: ValidatingWebhookConfiguration
  - group: lasuite.startx.fr
    kind: SuitePlatform
roles:
  - name: admin
    description: All privileges to the group system:cluster-admins in the project
    policies:
      - 'p, proj:lasuite:admin, *, *, */*, allow'
      - 'g, system:cluster-admins, role:admin'
    groups:
      - system:cluster-admins
{{- end -}}
{{- define "cluster-argocd.lasuiteGuard" -}}
{{- $vars := .vars | default dict -}}
{{- $o := "lasuite-operator" -}}
{{- $label := "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" -}}
{{- $sensitive := list "s3Endpoint" "s3SecretName" "s3Region" "bucketPrefix" -}}
{{- $required := dict "platformNamespace" $label "suiteNamespace" $label "argocdNamespace" $label "platformName" $label
      "domain" "^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$" "s3SecretName" "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$" -}}
{{- $optional := dict "cnpgSource" "^(certified-operators|community-operators)$" "bucketPrefix" "^[a-z0-9]+([.-][a-z0-9]+)*$" "s3Region" "^[a-z0-9]+(-[a-z0-9]+)*$"
      "s3Endpoint" "^https://([A-Za-z0-9]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?\\.){2,}[A-Za-z]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?(:[1-9][0-9]{0,4})?(/[-A-Za-z0-9._~/]*)?$" -}}
{{- range $k, $x := $vars -}}
{{- if not (or (hasKey $required $k) (hasKey $optional $k)) -}}{{- fail (printf "application.vars.%s is not a variable of this root (see the header of values-aoa-lasuite.yaml)" $k) -}}{{- end -}}
{{- if not (kindIs "string" $x) -}}{{- fail (printf "application.vars.%s must be a string, got %s" $k (kindOf $x)) -}}{{- end -}}
{{- if not (regexMatch "^[\\x21-\\x7e]*$" $x) -}}{{- fail (printf "application.vars.%s must hold printable ASCII characters only (no space, no line break)" $k) -}}{{- end -}}
{{- if regexMatch "[\"'`{}\\\\]" $x -}}{{- fail (printf "application.vars.%s holds a quote, a brace or a backslash" $k) -}}{{- end -}}
{{- end -}}
{{- range $k, $re := $required -}}
{{- $v := toString (index $vars $k | default "") -}}
{{- if not (regexMatch $re $v) -}}{{- if has $k $sensitive -}}{{- fail (printf "application.vars.%s is required and must be a valid name" $k) -}}{{- else -}}{{- fail (printf "application.vars.%s is required and must be a valid name, got %q" $k $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if gt (len (index $vars "domain")) 244 -}}{{- fail "application.vars.domain is longer than 244 characters" -}}{{- end -}}
{{- range $k, $re := $optional -}}
{{- $v := toString (index $vars $k | default "") -}}
{{- if and $v (not (regexMatch $re $v)) -}}{{- if has $k $sensitive -}}{{- fail (printf "application.vars.%s is not valid" $k) -}}{{- else -}}{{- fail (printf "application.vars.%s is not valid, got %q" $k $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if gt (len (toString (index $vars "bucketPrefix" | default ""))) 54 -}}{{- fail "application.vars.bucketPrefix is longer than 54 characters" -}}{{- end -}}
{{- if gt (len (toString (index $vars "s3Region" | default ""))) 30 -}}{{- fail "application.vars.s3Region is longer than 30 characters" -}}{{- end -}}
{{- if gt (len (toString (index $vars "s3SecretName" | default ""))) 253 -}}{{- fail "application.vars.s3SecretName is longer than 253 characters" -}}{{- end -}}
{{- $endpoint := toString (index $vars "s3Endpoint" | default "") -}}
{{- if $endpoint -}}
{{- if gt (len $endpoint) 253 -}}{{- fail "application.vars.s3Endpoint is longer than 253 characters" -}}{{- end -}}
{{- $host := regexReplaceAll "^https://([^/:]+).*$" $endpoint "${1}" | lower -}}
{{- if regexMatch "(^|\\.)(localhost|local|internal|svc|cluster|pod)$" $host -}}{{- fail "application.vars.s3Endpoint must be a DNS name of at least three labels that is not a local or cluster name (it is not resolved)" -}}{{- end -}}
{{- $port := regexReplaceAll "^https://[^/:]+:([0-9]+).*$" $endpoint "${1}" -}}
{{- if and (ne $port $endpoint) (gt (atoi $port) 65535) -}}{{- fail "application.vars.s3Endpoint has a port above 65535" -}}{{- end -}}
{{- end -}}
{{- $p := index $vars "platformNamespace" -}}
{{- $s := index $vars "suiteNamespace" -}}
{{- $a := index $vars "argocdNamespace" -}}
{{- $fixed := list "rhcertmanager-operator" "default-cloudnativedb" "opensearch-operator" "openshift-cluster-node-tuning-operator" "openshift-marketplace" -}}
{{- $reserved := concat (list $a $o "openshift-gitops" "argocd" "cnpg-system" "olm" "operators") $fixed -}}
{{- $clusterNs := "^(cert-manager.*|default|kube-.*|openshift.*)$" -}}
{{- range $k, $v := dict "platformNamespace" $p "suiteNamespace" $s -}}
{{- if or (has $v $reserved) (regexMatch $clusterNs $v) -}}{{- fail (printf "application.vars.%s (%s) is a namespace of the cluster or of the root: choose a namespace of its own" $k $v) -}}{{- end -}}
{{- end -}}
{{- if eq $p $s -}}{{- fail (printf "application.vars platformNamespace (%s) and suiteNamespace (%s) must be two different namespaces, and not %s" $p $s $o) -}}{{- end -}}
{{- if or (regexMatch "^(default|kube-.*|cert-manager.*)$" $a) (has $a (list "cnpg-system" "olm" "operators" "openshift-operators" "openshift-gitops-operator")) (has $a $fixed) (eq $a $o) (eq $a $p) (eq $a $s) -}}{{- fail (printf "application.vars.argocdNamespace (%s) is a namespace of the cluster or one of the namespaces of the root" $a) -}}{{- end -}}
{{- /* perimeter: one AppProject, named lasuite, frozen fields, safe destinations; every Application in it, on the cluster of the instance */ -}}
{{- $projects := list -}}
{{- if .Values.argocd_project -}}
{{- if not .Values.argocd_project.enabled -}}{{- fail "argocd_project.enabled must be true: the AppProject lasuite is part of this root" -}}{{- end -}}
{{- $projects = .Values.argocd_project.list | default list -}}
{{- end -}}
{{- if ne (len $projects) 1 -}}{{- fail (printf "argocd_project.list must hold exactly one AppProject, named lasuite, got %d" (len $projects)) -}}{{- end -}}
{{- $prj := index $projects 0 -}}
{{- if ne ($prj.name | default "") "lasuite" -}}{{- fail (printf "the AppProject must be named lasuite, got %q" ($prj.name | default "")) -}}{{- end -}}
{{- range $key, $_ := $prj -}}
{{- if not (has $key (list "name" "namespace" "description" "templated" "guard" "sourceRepos" "destinations" "clusterResourceWhitelist" "roles")) -}}{{- fail (printf "AppProject lasuite: the key %s is not allowed (the fields of this AppProject are frozen by the chart)" $key) -}}{{- end -}}
{{- end -}}
{{- $frozen := fromYaml (include "cluster-argocd.lasuiteProject" .) -}}
{{- range $key, $want := $frozen -}}
{{- if ne (toJson (get $prj $key)) (toJson $want) -}}{{- fail (printf "AppProject lasuite: %s differs from the chart (it is frozen: a values overlay can neither widen nor narrow it, a missing key falls back to a wildcard)" $key) -}}{{- end -}}
{{- end -}}
{{- /* the root renders nothing but the AppProject and the Applications */ -}}
{{- range $sw := list "project" "operator" "argocd" "argocd_repocreds" "argocd_export" -}}
{{- $v := get $.Values $sw -}}
{{- if and $v (kindIs "map" $v) $v.enabled -}}{{- fail (printf "%s.enabled must be false: the root renders nothing but the AppProject and the Applications" $sw) -}}{{- end -}}
{{- end -}}
{{- $incluster := "https://kubernetes.default.svc" -}}
{{- $prefixes := list "openshift" "kube" "default" "cert-manager" "olm" "operators" "cnpg-system" "argocd" "opensearch" "rhcertmanager" $a -}}
{{- $operatorExact := false -}}
{{- range $d := $prj.destinations | default list -}}
{{- $dns := toString ($d.namespace | default "") -}}
{{- range $dk, $_ := $d -}}
{{- if not (has $dk (list "namespace" "server")) -}}{{- fail (printf "AppProject lasuite: the destination key %s is not allowed (only namespace and server)" $dk) -}}{{- end -}}
{{- end -}}
{{- if ne ($d.server | default "") $incluster -}}{{- fail (printf "AppProject lasuite: the destination %q must be on %s" $dns $incluster) -}}{{- end -}}
{{- if eq $dns $o -}}{{- $operatorExact = true -}}{{- end -}}
{{- if contains "*" $dns -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,40}[a-z0-9])?-\\*$" $dns) -}}{{- fail (printf "AppProject lasuite: the destination %q is not an exact namespace or a pattern of the form <name>-*" $dns) -}}{{- end -}}
{{- $pre := trimSuffix "*" $dns -}}
{{- range $r := $prefixes -}}
{{- if or (hasPrefix $r $pre) (hasPrefix $pre $r) -}}{{- fail (printf "AppProject lasuite: the destination pattern %q crosses the reserved namespace family %s" $dns $r) -}}{{- end -}}
{{- end -}}
{{- else -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" $dns) -}}{{- fail (printf "AppProject lasuite: the destination %q is not a namespace name" $dns) -}}{{- end -}}
{{- if and (not (has $dns $fixed)) (ne $dns $o) (or (has $dns $reserved) (regexMatch $clusterNs $dns)) -}}{{- fail (printf "AppProject lasuite: the destination %q is a namespace of the cluster or of the root that the root does not use" $dns) -}}{{- end -}}
{{- end -}}
{{- if and (not (has $dns $fixed)) (not (hasPrefix "lasuite-" $dns)) -}}{{- fail (printf "AppProject lasuite: the destination %q must start with lasuite- (or be one of the fixed namespaces of the root)" $dns) -}}{{- end -}}
{{- end -}}
{{- if not $operatorExact -}}{{- fail (printf "AppProject lasuite: the operator namespace %s must be an exact destination" $o) -}}{{- end -}}
{{- range $k, $v := dict "platformNamespace" $p "suiteNamespace" $s -}}
{{- $fits := false -}}
{{- range $d := $prj.destinations | default list -}}
{{- $re := printf "^%s$" (regexReplaceAll "\\\\\\*" (regexQuoteMeta (toString $d.namespace)) "[-a-z0-9.]*") -}}
{{- if regexMatch $re $v -}}{{- $fits = true -}}{{- end -}}
{{- end -}}
{{- if not $fits -}}{{- fail (printf "application.vars.%s (%s) is outside the namespaces that the AppProject lasuite allows (its destinations, written in the values file)" $k $v) -}}{{- end -}}
{{- end -}}
{{- /* argocdNamespace is the namespace of the Argo CD instance that holds the Applications and the AppProject of this root */ -}}
{{- $rootDefault := "" -}}
{{- if .Values.project -}}{{- if .Values.project.project -}}{{- $rootDefault = .Values.project.project.name | default "" -}}{{- end -}}{{- end -}}
{{- if .Values.application -}}
{{- range $i, $app := .Values.application.list | default list -}}
{{- $ns := $app.namespace | default $rootDefault -}}
{{- if ne $ns $a -}}{{- fail (printf "application %s is in the namespace %q, not in application.vars.argocdNamespace (%s): the Argo CD instance that deploys this root is the one that holds its Applications" ($app.name | default "?") $ns $a) -}}{{- end -}}
{{- if ne ($app.project | default "") "lasuite" -}}{{- fail (printf "application %s is in the AppProject %q, not in lasuite" ($app.name | default "?") ($app.project | default "")) -}}{{- end -}}
{{- $src := $app.source | default dict -}}
{{- if hasKey $src "path" -}}{{- fail (printf "application %s: source.path is not allowed (a Helm repository source only)" ($app.name | default "?")) -}}{{- end -}}
{{- if not (regexMatch "^[0-9]+\\.[0-9]+\\.[0-9]+$" (toString ($src.rev | default $src.targetRevision | default ""))) -}}{{- fail (printf "application %s: source.rev must be an exact chart version such as 21.3.474, not a range or a branch" ($app.name | default "?")) -}}{{- end -}}
{{- if not $src.chart -}}{{- fail (printf "application %s must be a Helm repository source (source.chart): a path source takes another default repository" ($app.name | default "?")) -}}{{- end -}}
{{- $repo := $src.repo | default $src.repoURL | default "https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable" -}}
{{- if ne $repo (index (get $frozen "sourceRepos") 0) -}}{{- fail (printf "application %s reads another repository than the stable index of the chart" ($app.name | default "?")) -}}{{- end -}}
{{- if ne ($app.server | default $incluster) $incluster -}}{{- fail (printf "application %s deploys to %q, not to the cluster of the instance (%s)" ($app.name | default "?") $app.server $incluster) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $prjNs := $prj.namespace | default $rootDefault | default "openshift-gitops" -}}
{{- if ne $prjNs $a -}}{{- fail (printf "AppProject lasuite is in the namespace %q, not in application.vars.argocdNamespace (%s): the Argo CD instance that deploys this root is the one that holds its AppProject" $prjNs $a) -}}{{- end -}}
{{- end -}}
