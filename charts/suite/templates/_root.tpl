{{/*
Validation of the La Suite root (root.enabled true). The AppProject lasuite and the 15 Applications are templates of this chart
(root-appproject.yaml, root-applications.yaml), not values: nothing of their perimeter is read from a values file. What remains of
the guard that cluster-argocd carried up to 21.3.501 is the validation of the inputs, root.vars, and the refusal of a mix:
- root holds only enabled and vars; enabled is the boolean true or false, a string is refused;
- root.vars is set only when root.enabled is the boolean true (otherwise the Applications of the root would be pruned);
- application and argocd_project are not values of this chart (the old root of cluster-argocd): the refusal names root.vars;
- with root.enabled true, no other switch of the chart is enabled (the chart renders the root or the Suite, never both);
- every variable is a known name, a string of printable ASCII without a quote, a brace or a backslash, and at most 253 characters;
- the required variables are present and valid (the values of s3Endpoint, s3SecretName, s3Region and bucketPrefix are never printed in
  an error: an endpoint can carry credentials);
- the platform and the Suite namespaces are two different ordinary namespaces, not a namespace of the cluster or of the root, not the
  operator namespace, and each starts with lasuite- (they are the only destinations added to the six fixed ones of the AppProject);
- argocdNamespace is not a namespace of the cluster or of the root: the label argocd.argoproj.io/managed-by that the root gives to the
  namespaces lets the GitOps operator grant THAT instance its rights there.
The render fails with a message naming the variable. Context: the top-level values (.Values).
*/}}
{{- define "suite.root.validate" -}}
{{- if or (hasKey .Values "application") (hasKey .Values "argocd_project") -}}{{- fail "application and argocd_project are not values of chart suite: the variables of the La Suite root go under root.vars (see the suite README, section La Suite root)" -}}{{- end -}}
{{- $root := .Values.root | default dict -}}
{{- if not (kindIs "map" $root) -}}{{- fail "root must be a mapping" -}}{{- end -}}
{{- range $k, $_ := $root -}}{{- if not (has $k (list "enabled" "vars")) -}}{{- fail (printf "root.%s is not a key of the La Suite root (enabled, vars)" $k) -}}{{- end -}}{{- end -}}
{{- if not (kindIs "bool" $root.enabled) -}}{{- fail "root.enabled must be the boolean true or false: a string is refused" -}}{{- end -}}
{{- if not $root.enabled -}}
{{- if hasKey $root "vars" -}}{{- fail "root.vars is set while root.enabled is not true: the render would prune the Applications of the root" -}}{{- end -}}
{{- else -}}
{{- range $k, $v := .Values -}}
{{- if and (ne $k "root") (kindIs "map" $v) (hasKey $v "enabled") (eq (toString $v.enabled) "true") -}}{{- fail (printf "%s.enabled must be false: with root.enabled true the chart renders the root only" $k) -}}{{- end -}}
{{- end -}}
{{- $vars := $root.vars -}}
{{- if not (kindIs "map" $vars) -}}{{- fail "root.vars must be set when root.enabled is true (the variables of the root)" -}}{{- end -}}
{{- $required := dict "platformNamespace" "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" "suiteNamespace" "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" "argocdNamespace" "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" "platformName" "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" "domain" "^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$" "s3SecretName" "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$" "s3Endpoint" "^https://([A-Za-z0-9]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?\\.){2,}[A-Za-z]([-A-Za-z0-9]{0,61}[A-Za-z0-9])?(:[1-9][0-9]{0,4})?$" "cnpgSource" "^(certified-operators|community-operators)$" "bucketPrefix" "^[a-z0-9]+([.-][a-z0-9]+)*$" "s3Region" "^[a-z0-9]+(-[a-z0-9]+)*$" -}}
{{- $optional := dict -}}
{{- $sensitive := list "s3Endpoint" "s3SecretName" "s3Region" "bucketPrefix" -}}
{{- range $k, $x := $vars -}}
{{- if not (or (hasKey $required $k) (hasKey $optional $k)) -}}{{- fail (printf "root.vars.%s is not a variable of the La Suite root" $k) -}}{{- end -}}
{{- if not (kindIs "string" $x) -}}{{- fail (printf "root.vars.%s must be a string, got %s" $k (kindOf $x)) -}}{{- end -}}
{{- if not (regexMatch "^[\\x21-\\x7e]*$" $x) -}}{{- fail (printf "root.vars.%s must hold printable ASCII characters only (no space, no line break)" $k) -}}{{- end -}}
{{- if regexMatch "[\"'`{}\\\\]" $x -}}{{- fail (printf "root.vars.%s holds a quote, a brace or a backslash" $k) -}}{{- end -}}
{{- if gt (len $x) 253 -}}{{- fail (printf "root.vars.%s is longer than 253 characters" $k) -}}{{- end -}}
{{- end -}}
{{- range $k, $re := $required -}}
{{- $v := toString (index $vars $k | default "") -}}
{{- if not (regexMatch $re $v) -}}{{- if has $k $sensitive -}}{{- fail (printf "root.vars.%s is required and must be a valid name" $k) -}}{{- else -}}{{- fail (printf "root.vars.%s is required and must be a valid name, got %q" $k $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if gt (len (toString (index $vars "domain" | default ""))) 244 -}}{{- fail "root.vars.domain is longer than 244 characters" -}}{{- end -}}
{{- range $k, $re := $optional -}}
{{- $v := toString (index $vars $k | default "") -}}
{{- if and $v (not (regexMatch $re $v)) -}}{{- if has $k $sensitive -}}{{- fail (printf "root.vars.%s is not valid" $k) -}}{{- else -}}{{- fail (printf "root.vars.%s is not valid, got %q" $k $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if gt (len (toString (index $vars "bucketPrefix" | default ""))) 54 -}}{{- fail "root.vars.bucketPrefix is longer than 54 characters" -}}{{- end -}}
{{- if gt (len (toString (index $vars "s3Region" | default ""))) 30 -}}{{- fail "root.vars.s3Region is longer than 30 characters" -}}{{- end -}}
{{- $endpoint := toString (index $vars "s3Endpoint" | default "") -}}
{{- if gt (len $endpoint) 253 -}}{{- fail "root.vars.s3Endpoint is longer than 253 characters" -}}{{- end -}}
{{- if $endpoint -}}
{{- $host := regexReplaceAll "^https://([^/:]+).*$" $endpoint "${1}" | lower -}}
{{- if regexMatch "(^|\\.)(localhost|local|localdomain|internal|svc|cluster|pod|home\\.arpa)$" $host -}}{{- fail "root.vars.s3Endpoint must be a DNS name of at least three labels that is not a local or cluster name (it is not resolved)" -}}{{- end -}}
{{- $port := regexReplaceAll "^https://[^/:]+:([0-9]+).*$" $endpoint "${1}" -}}
{{- if and (ne $port $endpoint) (gt (atoi $port) 65535) -}}{{- fail "root.vars.s3Endpoint has a port above 65535" -}}{{- end -}}
{{- end -}}
{{- $p := index $vars "platformNamespace" -}}
{{- $s := index $vars "suiteNamespace" -}}
{{- $a := index $vars "argocdNamespace" -}}
{{- $o := "lasuite-operator" -}}
{{- $fixed := list "rhcertmanager-operator" "default-cloudnativedb" "opensearch-operator" "openshift-cluster-node-tuning-operator" "openshift-marketplace" -}}
{{- $reserved := concat (list $a $o "openshift-gitops" "argocd" "cnpg-system" "olm" "operators") $fixed -}}
{{- $clusterNs := "^(cert-manager.*|default|kube-.*|openshift.*)$" -}}
{{- range $k, $v := dict "platformNamespace" $p "suiteNamespace" $s -}}
{{- if or (has $v $reserved) (regexMatch $clusterNs $v) -}}{{- fail (printf "root.vars.%s (%s) is a namespace of the cluster or of the root: choose a namespace of its own" $k $v) -}}{{- end -}}
{{- end -}}
{{- range $k, $v := dict "platformNamespace" $p "suiteNamespace" $s -}}{{- if not (hasPrefix "lasuite-" $v) -}}{{- fail (printf "root.vars.%s (%s) must start with lasuite-: the AppProject lasuite allows exactly the two namespaces of root.vars" $k $v) -}}{{- end -}}{{- end -}}
{{- if eq $p $s -}}{{- fail (printf "root.vars platformNamespace (%s) and suiteNamespace (%s) must be two different namespaces, and not %s" $p $s $o) -}}{{- end -}}
{{- if or (regexMatch "^(default|kube-.*|cert-manager.*)$" $a) (has $a (list "cnpg-system" "olm" "operators" "openshift-operators" "openshift-gitops-operator")) (and (hasPrefix "openshift" $a) (ne $a "openshift-gitops")) (has $a $fixed) (eq $a $o) (eq $a $p) (eq $a $s) -}}{{- fail (printf "root.vars.argocdNamespace (%s) is refused: it is a namespace of the cluster (default, kube-*, any openshift* but openshift-gitops, cert-manager*, cnpg-system, olm, operators) or one of the namespaces of the root (the operators, the platform, the Suite)" $a) -}}{{- end -}}
{{- end -}}
{{- end -}}
