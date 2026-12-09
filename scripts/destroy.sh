#!/usr/bin/env bash
# Tear down without leaking billable resources.
#
# `terraform destroy` alone leaves orphans: the AWS Load Balancer Controller
# creates ALBs (and their security groups) that Terraform does not know
# about, and they then block VPC deletion and keep billing. So:
#   1. stop Argo CD from re-creating anything,
#   2. delete Ingresses and LoadBalancer Services and wait for AWS to remove the ALBs/NLBs,
#   3. then terraform destroy.
set -euo pipefail
cd "$(dirname "$0")/../terraform"

name=$(terraform output -raw cluster_name)
region=$(terraform output -raw region)
aws eks update-kubeconfig --name "$name" --region "$region" >/dev/null

echo "1/3 removing ApplicationSets and the bootstrap app"
kubectl -n argocd delete applicationsets.argoproj.io --all --wait=true || true
kubectl -n argocd delete applications.argoproj.io bootstrap --wait=true || true

echo "2/3 deleting Ingresses and LoadBalancer Services"
kubectl delete ingress --all -A --wait=true || true
kubectl get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}' |
  while read -r ns svc; do kubectl -n "$ns" delete svc "$svc" --wait=true; done

for _ in $(seq 1 60); do
  left=$(aws resourcegroupstaggingapi get-resources --region "$region" \
    --resource-type-filters elasticloadbalancing:loadbalancer \
    --tag-filters "Key=elbv2.k8s.aws/cluster,Values=$name" \
    --query 'length(ResourceTagMappingList)' --output text)
  [ "$left" = "0" ] && break
  echo "   waiting for $left load balancer(s) to be deleted"
  sleep 10
done

echo "3/3 terraform destroy"
terraform destroy -auto-approve
