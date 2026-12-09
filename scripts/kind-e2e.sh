#!/usr/bin/env bash
# Bring up the GitOps tree on a kind cluster the same way Terraform does on
# EKS: install Argo CD, register the cluster with labels and annotations,
# apply the add-on ApplicationSets, and wait until every app is Synced and
# Healthy. AWS-only add-ons must not be generated here.
#
#   scripts/kind-e2e.sh <git revision> [repo url]
set -euo pipefail

REV=${1:?usage: kind-e2e.sh <git revision> [repo url]}
REPO=${2:-https://github.com/Jayanth1308/eks-gitops-platform}
ARGOCD_CHART=$(sed -n 's/.*argocd_chart_version *= *"\(.*\)".*/\1/p' terraform/argocd.tf)

helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm install argo-cd argo/argo-cd --version "$ARGOCD_CHART" \
  -n argocd --create-namespace -f gitops/bootstrap/argocd-values.yaml --wait --timeout 5m

kubectl apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: in-cluster
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster
    environment: kind
    enable_metrics_server: "true"
    enable_kube_prometheus_stack: "true"
    enable_policies: "true"
    enable_podinfo: "true"
  annotations:
    addons_repo_url: "$REPO"
    addons_repo_revision: "$REV"
stringData:
  name: in-cluster
  server: https://kubernetes.default.svc
EOF

kubectl apply -f gitops/bootstrap/addons/

expected="kube-prometheus-stack-in-cluster metrics-server-in-cluster podinfo-in-cluster policies-in-cluster"
deadline=$((SECONDS + 900))
while :; do
  state=$(kubectl -n argocd get applications.argoproj.io \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.sync.status}/{.status.health.status}{"\n"}{end}' | sort)
  names=$(echo "$state" | cut -d= -f1 | xargs)
  if [ "$names" = "$expected" ] && ! echo "$state" | grep -qv '=Synced/Healthy'; then
    echo "all applications Synced/Healthy:"
    echo "$state"
    break
  fi
  if [ $SECONDS -gt $deadline ]; then
    echo "timed out; application state:" >&2
    echo "$state" >&2
    kubectl -n argocd get applications.argoproj.io -o yaml | grep -A8 'conditions:\|operationState:' >&2 || true
    exit 1
  fi
  sleep 15
done

if [ "$names" != "$expected" ]; then
  echo "unexpected applications (AWS add-ons generated on kind?): $names" >&2
  exit 1
fi
