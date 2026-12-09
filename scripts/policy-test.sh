#!/usr/bin/env bash
# Check the admission policies against the live API server with server-side
# dry runs: bad workloads are denied with the right reason in the enforced
# namespace, a compliant one is admitted, and other namespaces are untouched.
set -euo pipefail

fail=0

deny() {  # deny <name> <expected message fragment> <manifest>
  if out=$(echo "$3" | kubectl apply --dry-run=server -f - 2>&1); then
    echo "FAIL $1: admitted, expected denial"; fail=1
  elif echo "$out" | grep -q "$2"; then
    echo "ok   $1: denied ($2)"
  else
    echo "FAIL $1: denied for another reason: $out"; fail=1
  fi
}

allow() {  # allow <name> <manifest>
  if out=$(echo "$2" | kubectl apply --dry-run=server -f - 2>&1); then
    echo "ok   $1: admitted"
  else
    echo "FAIL $1: denied: $out"; fail=1
  fi
}

pod() {  # pod <namespace> <image> <extra container yaml>
  cat <<EOF
apiVersion: v1
kind: Pod
metadata: { name: policy-test, namespace: $1 }
spec:
  containers:
    - name: app
      image: $2
$3
EOF
}

GOOD='      resources: { requests: { cpu: 10m, memory: 16Mi }, limits: { memory: 32Mi } }
      readinessProbe: { httpGet: { path: /, port: 80 } }'

deny "latest tag" "image-tag" "$(pod apps nginx:latest "$GOOD")"
deny "untagged image" "image-tag" "$(pod apps nginx "$GOOD")"
deny "no resources" "resources" "$(pod apps nginx:1.27-alpine '      readinessProbe: { httpGet: { path: /, port: 80 } }')"
deny "no readiness probe" "readiness" \
  "$(pod apps nginx:1.27-alpine '      resources: { requests: { cpu: 10m, memory: 16Mi }, limits: { memory: 32Mi } }')"
deny "privileged" "privileged" "$(pod apps nginx:1.27-alpine "$GOOD
      securityContext: { privileged: true }")"

allow "compliant pod" "$(pod apps nginx:1.27-alpine "$GOOD")"
allow "digest-pinned image" \
  "$(pod apps nginx@sha256:0000000000000000000000000000000000000000000000000000000000000000 "$GOOD")"
allow "unenforced namespace" "$(pod default nginx:latest '')"

# The real workload in the enforced namespace is running, so the rules do not
# block a well-formed chart.
ready=$(kubectl -n apps get deploy podinfo -o jsonpath='{.status.readyReplicas}')
if [ "${ready:-0}" -ge 2 ]; then echo "ok   podinfo: $ready replicas ready under enforcement"; else
  echo "FAIL podinfo ready replicas: ${ready:-0}"; fail=1; fi

exit $fail
