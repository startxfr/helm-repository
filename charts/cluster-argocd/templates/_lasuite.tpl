{{/*
Guard of the La Suite numerique root (values-aoa-lasuite.yaml): its variables (application.vars) and its perimeter. It is called at the top of the helm
string of EVERY Application of that file and by the AppProject lasuite (templates/appproject.yaml: any AppProject named lasuite, or with `guard: true`), so
that it also runs when no Application is rendered. It prints nothing but the two namespaces it validated (YAML: templates/appproject.yaml renders the destinations of the AppProject from them, and from nothing else) and fails the whole render when:
- a variable is not declared below, is not a plain string, holds a character other than printable ASCII (a line break of any kind, including NEL, LS and
  PS, a space or a control character), or holds a quote, a brace or a backslash (those would end the `values: |` block of the helm string and add a key
  such as valuesObject);
- a required variable is empty or is not a valid name, or an optional one is set and is not valid. The values of s3Endpoint, s3SecretName, s3Region and
  bucketPrefix are never printed in an error (an endpoint can carry credentials);
- the platform and the Suite namespaces are not two different, ordinary namespaces (not a namespace of the cluster or of the root, not the operator
  namespace), or one of them does not start with lasuite- (the two namespaces of the variables are the only destinations added to the six). An empty namespace in the subject of a RoleBinding means the
  namespace of the binding itself: a ServiceAccount of that name created by a tenant would get the role. The operator namespace is not a variable: it is the
  fixed literal lasuite-operator below, created by an administrator before the first sync (README);
- argocdNamespace is not the namespace of every Application and of the AppProject of the root: the label argocd.argoproj.io/managed-by that it
  gives to the namespaces lets the GitOps operator grant THAT instance its rights there, so it must be the instance that deploys the root;
- the perimeter is not the one of the chart: the list of AppProjects is not exactly one project named lasuite, an Application is not in that project or
  does not deploy to the cluster of the instance, or the AppProject carries a key, a source repository, a cluster resource whitelist, a role or a list of
  destinations other than the ones frozen in cluster-argocd.lasuiteProject below (the five operator namespaces and lasuite-operator, exact and in-cluster; an
  overlay can neither add, drop, rename nor duplicate one). platformNamespace and suiteNamespace are not written in a values file: the chart adds each one as an
  exact destination, from the values that this guard validated, and a value that does not start with lasuite- is refused. Whoever writes a values file or a
  valuesObject is a values author: freezing these fields here makes an overlay that changes the AppProject fail while the guard runs.
- an Application is not what the file writes: a chart other than the five of the root, a rev with a leading zero, a helm string with a key other than values at
  the left margin, a character other than printable ASCII or a template action other than {{ .vars.NAME }} (the guard call and a comment excepted), a
  destinationNamespace with another action, a syncPolicy that is not automated/syncOptions/retry, lacks CreateNamespace=false or FailOnSharedResource=true or holds
  another sync option, or an ignoreDifferences outside a closed list of kinds and plain paths; syncPolicy and ignoreDifferences hold printable ASCII and LF only. Each of the 15 Applications is frozen whole: the sha256 of its entry must be the one of cluster-argocd.lasuiteValues below (no values: key can be added, and no
  chart, rev, destination or wave can change). The values of application.vars stay the free input.
The guard checks the form of the values, not who owns a namespace and not that it exists (README, "Enrolment of the namespaces").
Context: the dict given to tpl, {vars, Values}.
*/}}
{{- define "cluster-argocd.lasuiteProject" -}}
sourceRepos:
  - 'https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable'
destinations:
  - namespace: rhcertmanager-operator
    server: https://kubernetes.default.svc
  - namespace: default-cloudnativedb
    server: https://kubernetes.default.svc
  - namespace: opensearch-operator
    server: https://kubernetes.default.svc
  - namespace: openshift-cluster-node-tuning-operator
    server: https://kubernetes.default.svc
  - namespace: openshift-marketplace
    server: https://kubernetes.default.svc
  - namespace: lasuite-operator
    server: https://kubernetes.default.svc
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
{{/*
Every Application of the root, frozen whole: the sha256 of the JSON of its entry as it is written in values-aoa-lasuite.yaml (toJson, keys sorted: chart, rev, repository,
destination, wave, helm text before tpl, sync policy, ignored differences, every key but namespace, which the guard compares with argocdNamespace). The variables are the {{ .vars.NAME }} that the helm text holds, and they are validated by the guard. A values author cannot override it: it lives here, not in a
values file. Whoever changes an Application (a pin included) in values-aoa-lasuite.yaml regenerates this table with
`LASUITE_PRINT_DIGESTS=1 tests/lasuite/root.sh`, and the test checks that the table is the one of the shipped file. The names are the 15 Applications of the root.
*/}}
{{- define "cluster-argocd.lasuiteValues" -}}
lasuite-certmanager-project: a790e72f3116e96b2cefb457cb0ed1d5121f717dffe1ea63b6734138a62ad168
lasuite-certmanager-operator: 5106e2b9bf8f46eaae8d7b0c251862495cb6e74d3fef63142ada89141f1263e5
lasuite-cloudnativedb-project: be759ac55a3cb60554c08c4e315167ef5a6b30ddd7faf08cab85777d865bb895
lasuite-cloudnativedb-operator: 9fb790f6fc938c8195449989c72533b307b3a3262c61947fb505dbb793efdba0
lasuite-opensearch-project: eca7b278ed3b9b2528fe79b2d851f709028aa6663a4d34a2cb75d7e60cf49b5a
lasuite-opensearch-operator: 62f8b174e1307cd4f5ae0bc52ae18ac26fd2972af84fc19c2098bca0b32688c5
lasuite-opensearch-app: d6e0ad6aa60521f0a1e94ddbc83211d13cda34a74ea345be1b0e49679f3c6eaa
lasuite-project: 262e3331da8a74ff69eb17309923a6d1ddee72497e993542f0e8ff28929fbf57
lasuite-operator: 8a8406105fc69708f8ec2595b17ddac84c7fa630199a8a6b70c9c514cb78312d
lasuite-rhbk-project: 994355a95563b59c22012d81eb75852a4bbea90bcfcc139fd68ab95f2a25c381
lasuite-rhbk-operator: 70dd78d7066f98f54cc3ce23a8b5382e76b27e319ef8fc2caace0e8c1045acff
lasuite-opensearch-bindings-app: 0a2fb2951be0070b553b70ce9368fdbf9abf902ede5eff74ee61e8c510b925d8
lasuite-platform-app: 73cdec692d67b8848952ee380216066cbf6222dc0723c2a3b0bfdd4135268e08
lasuite-suite-project: f769f51fea0ed543791fbc8350a69b3c902d0d9505d1c032106a69028998d23d
lasuite-suite-app: fab7dd28296b5aa0dd386815cb9b7ca7aa9cef391ee45657380898e2a8576794
{{- end -}}
{{/*
The destinations of the AppProject lasuite, as YAML (templates/appproject.yaml): the six frozen ones of cluster-argocd.lasuiteProject, then the two namespaces
that the guard returned (platformNamespace, suiteNamespace), each as an exact destination on the cluster of the instance. The argument is the mapping that the
guard returns, never application.vars. It fails on an error map (fromYaml) and on a value that is not a lasuite- namespace name, so a direct call cannot
render a null destination. toYaml renders every value, so no namespace is spliced into text.
*/}}
{{- define "cluster-argocd.lasuiteDestinations" -}}
{{- if hasKey . "Error" -}}{{- fail "cluster-argocd.lasuiteDestinations: the input is an error map (fromYaml), refused" -}}{{- end -}}
{{- $dests := (fromYaml (include "cluster-argocd.lasuiteProject" .)).destinations -}}
{{- range $k := list "platformNamespace" "suiteNamespace" -}}
{{- $v := toString (index $ $k | default "") -}}
{{- if not (regexMatch "^lasuite-[a-z0-9]([-a-z0-9]{0,53}[a-z0-9])?$" $v) -}}{{- fail (printf "cluster-argocd.lasuiteDestinations: %s is not a lasuite- namespace name" $k) -}}{{- end -}}
{{- $dests = append $dests (dict "namespace" $v "server" "https://kubernetes.default.svc") -}}
{{- end -}}
{{- toYaml $dests -}}
{{- end -}}
{{- define "cluster-argocd.lasuiteGuard" -}}
{{- $vars := .vars | default dict -}}
{{- $o := "lasuite-operator" -}}
{{- $act := "\\{\\{ \\.vars\\.[A-Za-z0-9]+( \\| default \"[^\"{}\\\\]*\")? \\}\\}" -}}
{{- $guardCall := "{{- $_ := include \"cluster-argocd.lasuiteGuard\" . }}" -}}
{{- $comment := "^\\{\\{/\\*[^*]*(\\*+[^*/][^*]*)*\\*+/\\}\\}$" -}}
{{- $label := "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" -}}
{{- $sensitive := list "s3Endpoint" "s3SecretName" "s3Region" "bucketPrefix" -}}
{{- $required := dict "platformNamespace" $label "suiteNamespace" $label "argocdNamespace" $label "platformName" $label
      "domain" "^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$" "s3SecretName" "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$"
      "s3Endpoint" "^https://([A-Za-z0-9]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?\\.){2,}[A-Za-z]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?(:[1-9][0-9]{0,4})?$" -}}
{{- $optional := dict "cnpgSource" "^(certified-operators|community-operators)$" "bucketPrefix" "^[a-z0-9]+([.-][a-z0-9]+)*$" "s3Region" "^[a-z0-9]+(-[a-z0-9]+)*$" -}}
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
{{- if regexMatch "(^|\\.)(localhost|local|localdomain|internal|svc|cluster|pod|home\\.arpa)$" $host -}}{{- fail "application.vars.s3Endpoint must be a DNS name of at least three labels that is not a local or cluster name (it is not resolved)" -}}{{- end -}}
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
{{- range $k, $v := dict "platformNamespace" $p "suiteNamespace" $s -}}{{- if not (hasPrefix "lasuite-" $v) -}}{{- fail (printf "application.vars.%s (%s) must start with lasuite-: the namespaces of the root are lasuite-* names, and the AppProject lasuite allows exactly the two names of application.vars" $k $v) -}}{{- end -}}{{- end -}}
{{- if eq $p $s -}}{{- fail (printf "application.vars platformNamespace (%s) and suiteNamespace (%s) must be two different namespaces, and not %s" $p $s $o) -}}{{- end -}}
{{- if or (regexMatch "^(default|kube-.*|cert-manager.*)$" $a) (has $a (list "cnpg-system" "olm" "operators" "openshift-operators" "openshift-gitops-operator")) (and (hasPrefix "openshift" $a) (ne $a "openshift-gitops")) (has $a $fixed) (eq $a $o) (eq $a $p) (eq $a $s) -}}{{- fail (printf "application.vars.argocdNamespace (%s) is refused: it is a namespace of the cluster (default, kube-*, any openshift* but openshift-gitops, cert-manager*, cnpg-system, olm, operators) or one of the namespaces of the root (the operators, the platform, the Suite)" $a) -}}{{- end -}}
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
{{- if not (has $key (list "name" "namespace" "description" "guard" "sourceRepos" "destinations" "clusterResourceWhitelist" "roles")) -}}{{- fail (printf "AppProject lasuite: the key %s is not allowed (the fields of this AppProject are frozen by the chart)" $key) -}}{{- end -}}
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
{{- /* the destinations are frozen above (six, exact, in-cluster): nothing to check here. platformNamespace and suiteNamespace are the names validated in this guard: they are returned at the end, and templates/appproject.yaml adds them as exact destinations */ -}}
{{- /* argocdNamespace is the namespace of the Argo CD instance that holds the Applications and the AppProject of this root */ -}}
{{- $rootDefault := "" -}}
{{- if .Values.project -}}{{- if .Values.project.project -}}{{- $rootDefault = .Values.project.project.name | default "" -}}{{- end -}}{{- end -}}
{{- /* the SET of the Applications is frozen too: exactly the names of the table, in any order. A dropped -project Application leaves the namespaces that the root deploys into without Namespace, labels, RoleBinding and Prune=false; a dropped Application with a finalizer is pruned, and its finalizer deletes what it deployed */ -}}
{{- $digests := fromYaml (include "cluster-argocd.lasuiteValues" .) -}}
{{- $names := list -}}{{- range $app := ((.Values.application | default dict).list | default list) -}}{{- $names = append $names (toString ($app.name | default "")) -}}{{- end -}}
{{- if ne (len $names) (len (uniq $names)) -}}{{- fail "application.list holds two Applications with the same name" -}}{{- end -}}
{{- if ne (join "," (sortAlpha $names)) (join "," (sortAlpha (keys $digests))) -}}{{- fail (printf "application.list must hold exactly the %d Applications of this root, each once (the set is frozen: no Application can be dropped or added)" (len $digests)) -}}{{- end -}}
{{- if .Values.application -}}
{{- range $i, $app := .Values.application.list | default list -}}
{{- if not (regexMatch "^lasuite-[a-z0-9]([-a-z0-9]{0,41}[a-z0-9])?$" (toString ($app.name | default ""))) -}}{{- fail (printf "application %q: the name must be a DNS label that starts with lasuite- (lowercase letters, digits and dashes, at most 51 characters: it is the stem of a label of 63; another root must not be overwritten)" (toString ($app.name | default ""))) -}}{{- end -}}
{{- /* the text of the values of the Application is the shipped one: an Application that is not one of the 15 of the root, or whose helm string differs by one character, is refused. The reference is the table above, in this chart */ -}}
{{- $want := get $digests (toString ($app.name | default "")) -}}
{{- if not $want -}}{{- fail (printf "application %q is not one of the Applications of this root: an Application is frozen whole to the shipped entry" (toString ($app.name | default ""))) -}}{{- end -}}
{{- if ne (sha256sum (toJson (omit $app "namespace"))) $want -}}{{- fail (printf "application %s: its entry is not the shipped entry (an Application is frozen whole: chart, rev, repository, destination, wave, helm text, sync policy, ignored differences; a change goes through values-aoa-lasuite.yaml and the table of templates/_lasuite.tpl)" ($app.name | default "?")) -}}{{- end -}}
{{- if ne (toString $app.templated) "true" -}}{{- fail (printf "application %s: templated must be true" ($app.name | default "?")) -}}{{- end -}}
{{- $ns := $app.namespace | default $rootDefault -}}
{{- if ne $ns $a -}}{{- fail (printf "application %s is in the namespace %q, not in application.vars.argocdNamespace (%s): the Argo CD instance that deploys this root is the one that holds its Applications" ($app.name | default "?") $ns $a) -}}{{- end -}}
{{- if ne ($app.project | default "") "lasuite" -}}{{- fail (printf "application %s is in the AppProject %q, not in lasuite" ($app.name | default "?") ($app.project | default "")) -}}{{- end -}}
{{- $src := $app.source | default dict -}}
{{- if hasKey $src "path" -}}{{- fail (printf "application %s: source.path is not allowed (a Helm repository source only)" ($app.name | default "?")) -}}{{- end -}}
{{- if not (regexMatch "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$" (toString ($src.rev | default $src.targetRevision | default ""))) -}}{{- fail (printf "application %s: source.rev must be an exact chart version such as 21.3.474, not a range or a branch" ($app.name | default "?")) -}}{{- end -}}
{{- if not $src.chart -}}{{- fail (printf "application %s must be a Helm repository source (source.chart): a path source takes another default repository" ($app.name | default "?")) -}}{{- end -}}
{{- if not (has (toString $src.chart) (list "cluster-certmanager" "cluster-cloudnativedb" "cluster-rhbk" "cluster-lasuite" "cluster-opensearch")) -}}{{- fail (printf "application %s: source.chart %q is not one of the five charts of this root" ($app.name | default "?") (toString $src.chart)) -}}{{- end -}}
{{- /* destinationNamespace and helm: the only template actions are {{ .vars.NAME }} (and | default "literal"), the guard call and a comment; helm holds the key values only */ -}}
{{- if not (regexMatch "^[\\n -~]*$" (toString ($app.destinationNamespace | default ""))) -}}{{- fail (printf "application %s: destinationNamespace holds a character other than printable ASCII and line feeds" ($app.name | default "?")) -}}{{- end -}}
{{- if contains "{{" (regexReplaceAll $act (toString ($app.destinationNamespace | default "")) "") -}}{{- fail (printf "application %s: destinationNamespace holds a template action other than .vars.NAME" ($app.name | default "?")) -}}{{- end -}}
{{- $helm := toString ($app.helm | default "") -}}
{{- if not (regexMatch "^[\\n -~]*$" $helm) -}}{{- fail (printf "application %s: helm holds a character other than printable ASCII and line feeds" ($app.name | default "?")) -}}{{- end -}}
{{- if and $helm (ne (len (regexFindAll "(?m)^values: \\|$" $helm -1)) 1) -}}{{- fail (printf "application %s: helm must hold exactly one key values (an indented mapping without it would carry the other helm keys)" ($app.name | default "?")) -}}{{- end -}}
{{- range $ln := splitList "\n" $helm -}}
{{- if not (or (regexMatch "^( .*)?$" $ln) (eq $ln "values: |") (eq $ln $guardCall) (regexMatch $comment $ln)) -}}{{- fail (printf "application %s: helm may hold the key values only (a line at the left margin must be `values: |`, the guard call or a comment): valueFiles, parameters, fileParameters and the other helm keys are refused" ($app.name | default "?")) -}}{{- end -}}
{{- if not (or (eq $ln $guardCall) (regexMatch $comment $ln) (not (contains "{{" (regexReplaceAll $act $ln "")))) -}}{{- fail (printf "application %s: helm holds a template action other than .vars.NAME, the guard call or a comment" ($app.name | default "?")) -}}{{- end -}}
{{- end -}}
{{- /* syncPolicy: no namespace created, no shared resource adopted, a closed list of options */ -}}
{{- $dn := toString ($app.destinationNamespace | default "") -}}
{{- if not $dn -}}{{- fail (printf "application %s: destinationNamespace is required (an Application without it deploys to its own namespace)" ($app.name | default "?")) -}}{{- end -}}
{{- if $dn -}}{{- if contains "{{" $dn -}}{{- if not (regexMatch "^\\{\\{ \\.vars\\.(platformNamespace|suiteNamespace) \\}\\}$" $dn) -}}{{- fail (printf "application %s: a templated destinationNamespace is {{ .vars.platformNamespace }} or {{ .vars.suiteNamespace }}" ($app.name | default "?")) -}}{{- end -}}{{- else if not (or (has $dn $fixed) (eq $dn $o)) -}}{{- fail (printf "application %s: a literal destinationNamespace is one of the namespaces of the operators of the root, got %q" ($app.name | default "?") $dn) -}}{{- end -}}{{- end -}}
{{- /* syncPolicy and ignoreDifferences are spliced raw by templates/application.yaml (nindent indents after a line feed only) and parsed here: with a line break other than LF the parser and the splice would not see the same lines */ -}}
{{- if not (regexMatch "^[\\n -~]*$" (toString ($app.syncPolicy | default ""))) -}}{{- fail (printf "application %s: syncPolicy holds a character other than printable ASCII and line feeds" ($app.name | default "?")) -}}{{- end -}}
{{- if not (regexMatch "^[\\n -~]*$" (toString ($app.ignoreDifferences | default ""))) -}}{{- fail (printf "application %s: ignoreDifferences holds a character other than printable ASCII and line feeds" ($app.name | default "?")) -}}{{- end -}}
{{- if or (regexMatch "(?m)^(---|\\.\\.\\.)" (toString ($app.syncPolicy | default ""))) (regexMatch "(?m)^(---|\\.\\.\\.)" (toString ($app.ignoreDifferences | default ""))) -}}{{- fail (printf "application %s: syncPolicy and ignoreDifferences hold one YAML document: a line that starts with --- or ... is refused" ($app.name | default "?")) -}}{{- end -}}
{{- $spTop := regexFindAll "(?m)^[A-Za-z]+:" (toString ($app.syncPolicy | default "")) -1 -}}
{{- if ne (len $spTop) (len (uniq $spTop)) -}}{{- fail (printf "application %s: syncPolicy holds a key twice (the parsers do not agree on which one wins)" ($app.name | default "?")) -}}{{- end -}}
{{- $sp := fromYaml (toString ($app.syncPolicy | default "")) -}}
{{- if or (not $sp) (hasKey $sp "Error") -}}{{- fail (printf "application %s: syncPolicy must be a YAML mapping" ($app.name | default "?")) -}}{{- end -}}
{{- range $spk, $_ := $sp -}}{{- if not (has $spk (list "automated" "syncOptions" "retry")) -}}{{- fail (printf "application %s: syncPolicy.%s is not allowed" ($app.name | default "?") $spk) -}}{{- end -}}{{- end -}}
{{- $opts := get $sp "syncOptions" | default list -}}
{{- if not (kindIs "slice" $opts) -}}{{- fail (printf "application %s: syncPolicy.syncOptions must be a list" ($app.name | default "?")) -}}{{- end -}}
{{- range $o := $opts -}}{{- if not (has $o (list "CreateNamespace=false" "RespectIgnoreDifferences=true" "FailOnSharedResource=true" "ServerSideApply=true")) -}}{{- fail (printf "application %s: the sync option %v is not allowed" ($app.name | default "?") $o) -}}{{- end -}}{{- end -}}
{{- if not (and (has "CreateNamespace=false" $opts) (has "FailOnSharedResource=true" $opts)) -}}{{- fail (printf "application %s: syncPolicy.syncOptions must hold CreateNamespace=false and FailOnSharedResource=true" ($app.name | default "?")) -}}{{- end -}}
{{- $auto := get $sp "automated" -}}
{{- if and (hasKey $sp "automated") (not (kindIs "map" $auto)) -}}{{- fail (printf "application %s: syncPolicy.automated must be a mapping" ($app.name | default "?")) -}}{{- end -}}
{{- if kindIs "map" $auto -}}{{- range $ak, $av := $auto -}}{{- if not (has $ak (list "prune" "selfHeal")) -}}{{- fail (printf "application %s: syncPolicy.automated.%s is not allowed" ($app.name | default "?") $ak) -}}{{- end -}}{{- if not (kindIs "bool" $av) -}}{{- fail (printf "application %s: syncPolicy.automated.%s must be true or false" ($app.name | default "?") $ak) -}}{{- end -}}{{- end -}}{{- end -}}
{{- $retry := get $sp "retry" -}}
{{- if hasKey $sp "retry" -}}
{{- if not (kindIs "map" $retry) -}}{{- fail (printf "application %s: syncPolicy.retry must be a mapping" ($app.name | default "?")) -}}{{- end -}}
{{- range $rk, $rv := $retry -}}{{- if not (has $rk (list "limit" "backoff")) -}}{{- fail (printf "application %s: syncPolicy.retry.%s is not allowed" ($app.name | default "?") $rk) -}}{{- end -}}{{- end -}}
{{- if hasKey $retry "limit" -}}{{- if not (and (kindIs "float64" $retry.limit) (ge $retry.limit 0.0) (le $retry.limit 20.0)) -}}{{- fail (printf "application %s: syncPolicy.retry.limit must be a number from 0 to 20" ($app.name | default "?")) -}}{{- end -}}{{- end -}}
{{- if hasKey $retry "backoff" -}}{{- if not (kindIs "map" $retry.backoff) -}}{{- fail (printf "application %s: syncPolicy.retry.backoff must be a mapping" ($app.name | default "?")) -}}{{- end -}}
{{- range $bk, $bv := $retry.backoff -}}{{- if not (and (has $bk (list "duration" "factor" "maxDuration")) (regexMatch "^[0-9]+(\\.[0-9]+)?[smh]?$" (toString $bv))) -}}{{- fail (printf "application %s: syncPolicy.retry.backoff.%s is not allowed or is not a number or a duration" ($app.name | default "?") $bk) -}}{{- end -}}{{- end -}}{{- end -}}
{{- end -}}
{{- /* ignoreDifferences: a closed list of kinds, and fields below the second level of the object */ -}}
{{- range $ig := fromYamlArray (toString ($app.ignoreDifferences | default "[]")) -}}
{{- if not (kindIs "map" $ig) -}}{{- fail (printf "application %s: ignoreDifferences must be a list of mappings" ($app.name | default "?")) -}}{{- end -}}
{{- range $ik, $_ := $ig -}}{{- if not (has $ik (list "group" "kind" "jsonPointers" "jqPathExpressions")) -}}{{- fail (printf "application %s: ignoreDifferences.%s is not allowed" ($app.name | default "?") $ik) -}}{{- end -}}{{- end -}}
{{- if not (has (printf "%s/%s" (toString ($ig.group | default "")) (toString ($ig.kind | default ""))) (list "operators.coreos.com/OperatorGroup" "admissionregistration.k8s.io/ValidatingWebhookConfiguration" "/Namespace" "lasuite.startx.fr/SuitePlatform" "lasuite.startx.fr/Suite")) -}}{{- fail (printf "application %s: ignoreDifferences may name only the kinds that this root needs (OperatorGroup, ValidatingWebhookConfiguration, Namespace, SuitePlatform, Suite)" ($app.name | default "?")) -}}{{- end -}}
{{- $jp := $ig.jsonPointers | default list -}}
{{- $jq := $ig.jqPathExpressions | default list -}}
{{- if not (and (kindIs "slice" $jp) (kindIs "slice" $jq) (gt (add (len $jp) (len $jq)) 0)) -}}{{- fail (printf "application %s: ignoreDifferences needs jsonPointers or jqPathExpressions, as lists" ($app.name | default "?")) -}}{{- end -}}
{{- range $x := concat $jp $jq -}}{{- if or (contains "managed-by" (toString $x)) (contains "lasuite.startx.fr" (toString $x)) (regexMatch "^(/metadata/(labels|annotations)|\\.metadata\\.(labels|annotations))$" (toString $x)) -}}{{- fail (printf "application %s: ignoreDifferences must not hide the labels and annotations of the root (managed-by, lasuite.startx.fr, or a whole labels or annotations map)" ($app.name | default "?")) -}}{{- end -}}{{- end -}}
{{- range $x := $jp -}}{{- if not (regexMatch "^(/[A-Za-z0-9._~-]+){2,}$" (toString $x)) -}}{{- fail (printf "application %s: ignoreDifferences.jsonPointers holds a pointer that is not below the second level" ($app.name | default "?")) -}}{{- end -}}{{- end -}}
{{- range $x := $jq -}}{{- if not (regexMatch "^\\.(metadata|spec|webhooks\\[\\])((\\.[A-Za-z0-9_-]+)|(\\.\"[A-Za-z0-9./_-]+\")|(\\[\\]))+$" (toString $x)) -}}{{- fail (printf "application %s: ignoreDifferences.jqPathExpressions holds an expression that is not a plain path" ($app.name | default "?")) -}}{{- end -}}{{- end -}}
{{- /* and, last, the exact paths that this root ignores, per kind: nothing else is ignored */ -}}
{{- $gk := printf "%s/%s" (toString ($ig.group | default "")) (toString ($ig.kind | default "")) -}}
{{- $okPaths := dict "operators.coreos.com/OperatorGroup" (list "/metadata/annotations/olm.providedAPIs" "/spec/upgradeStrategy") "admissionregistration.k8s.io/ValidatingWebhookConfiguration" (list ".webhooks[].clientConfig.caBundle") "/Namespace" (list ".metadata.labels.\"pod-security.kubernetes.io/enforce\"" ".metadata.labels.\"pod-security.kubernetes.io/audit\"" ".metadata.labels.\"pod-security.kubernetes.io/warn\"" ".metadata.annotations.\"lsn.startx.fr/pod-security-set-by\"") "lasuite.startx.fr/SuitePlatform" (list "/metadata/finalizers") "lasuite.startx.fr/Suite" (list "/metadata/finalizers") -}}
{{- range $x := concat $jp $jq -}}{{- if not (has (toString $x) (get $okPaths $gk)) -}}{{- fail (printf "application %s: ignoreDifferences for %s may ignore only the paths that this root ignores (%s)" ($app.name | default "?") $gk (join ", " (get $okPaths $gk))) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- $repo := $src.repo | default $src.repoURL | default "https://sx-helm-repository-prod.s3.eu-west-3.amazonaws.com/stable" -}}
{{- if ne $repo (index (get $frozen "sourceRepos") 0) -}}{{- fail (printf "application %s reads another repository than the stable index of the chart" ($app.name | default "?")) -}}{{- end -}}
{{- if ne ($app.server | default $incluster) $incluster -}}{{- fail (printf "application %s deploys to %q, not to the cluster of the instance (%s)" ($app.name | default "?") $app.server $incluster) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "map" (.Values.application | default "")) -}}{{- fail "application must be set: the root renders its 15 Applications" -}}{{- end -}}
{{- if not .Values.application.enabled -}}{{- fail "application.enabled must be true: with it false the root renders no Application, its parent Application prunes the 15 children, and those with a finalizer delete what they deployed" -}}{{- end -}}
{{- $prjNs := $prj.namespace | default $rootDefault | default "openshift-gitops" -}}
{{- if ne $prjNs $a -}}{{- fail (printf "AppProject lasuite is in the namespace %q, not in application.vars.argocdNamespace (%s): the Argo CD instance that deploys this root is the one that holds its AppProject" $prjNs $a) -}}{{- end -}}
{{- /* the return: the two namespaces validated above, read by cluster-argocd.lasuiteDestinations (templates/appproject.yaml), its only consumer */ -}}
{{- toYaml (dict "platformNamespace" $p "suiteNamespace" $s) -}}
{{- end -}}
