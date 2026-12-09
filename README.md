# eks-gitops-platform

[![ci](https://github.com/Jayanth1308/eks-gitops-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/Jayanth1308/eks-gitops-platform/actions/workflows/ci.yml)
![terraform](https://img.shields.io/badge/terraform-1.9%2B-7B42BC)
![argo cd](https://img.shields.io/badge/Argo%20CD-3.x-EF7B4D)
[![license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

An EKS cluster built with Terraform and run with Argo CD. Terraform creates
only what Git cannot: the network, the cluster, IAM, and Argo CD itself.
Everything that runs inside the cluster is defined in [`gitops/`](gitops) and
synced by Argo CD.

The same Git tree also runs on a kind cluster in CI, so every change to the
platform is deployed and tested before it reaches AWS.

```
 terraform apply                                     git push
      │                                                  │
      ▼                                                  ▼
 VPC (2 AZs, 1 NAT) ─ EKS 1.36 ─ spot node group     gitops/
 Pod Identity roles (LB controller, External Secrets)  bootstrap/addons/  one ApplicationSet per add-on
 Argo CD + cluster secret ─────────────────────────▶  policies/          admission rules (CEL)
   labels:  enable_<addon>: "true"                     charts/            small local charts
   annotations: region, VPC id, cluster name, git revision
```

## How the pieces connect

**Terraform hands off to Argo CD through one Kubernetes Secret.** Argo CD
uses that Secret to register the cluster. Its labels decide which add-ons run;
its annotations carry what the add-ons need to know about AWS. Each add-on is
an ApplicationSet with a cluster generator:

| Add-on | Selected by | Gets from the cluster secret |
|---|---|---|
| metrics-server | `enable_metrics_server` | `environment` (kind needs `--kubelet-insecure-tls`) |
| kube-prometheus-stack | `enable_kube_prometheus_stack` | |
| Admission policies | `enable_policies` | Git repo and revision |
| podinfo (sample app) | `enable_podinfo` | `environment`; on AWS it gets an ALB Ingress |
| AWS Load Balancer Controller | `enable_aws_load_balancer_controller` | Cluster name, region, VPC id |
| External Secrets + ClusterSecretStore | `enable_external_secrets` | Region |

Terraform labels the EKS cluster with all six. CI labels kind with the first
four. The AWS-only add-ons are never generated there, and the e2e test checks
that.

**No static credentials anywhere.**

- The AWS Load Balancer Controller and External Secrets get IAM roles through
  **EKS Pod Identity**, each bound to one service account.
- External Secrets can read only secrets named `<cluster-name>/*`.
- Cluster admin is an EKS access entry for whoever ran `terraform apply`, not
  the old `aws-auth` ConfigMap.

**Admission policies without a policy engine.**
[`gitops/policies/workload-baseline.yaml`](gitops/policies/workload-baseline.yaml)
is a native `ValidatingAdmissionPolicy` in CEL, GA since Kubernetes 1.30. In
namespaces labelled `platform.gitops/policy=enforce`, it requires:

- a pinned image tag or digest
- CPU and memory requests and a memory limit
- a readiness probe
- no privileged containers, `hostNetwork` or `hostPID`

The API server evaluates it, so there is no controller to run or upgrade.

## Cost

This is the one project in my portfolio that bills while it runs. Rough
on-demand prices in `ap-south-1`; check the AWS pricing pages before relying
on them.

| Item | Approx. per hour |
|---|---|
| EKS control plane (standard support) | $0.10 |
| NAT gateway (one, not one per AZ) | ~$0.06, plus data |
| 2 × t3.large-class **spot** nodes | ~$0.03–0.04 each, varies |
| ALB for podinfo | ~$0.02, plus LCUs |
| Public IPv4 addresses (NAT, ALB) | $0.005 each |
| **Total** | **about $0.25–0.30/hour** |

- **A two-hour test run costs about $0.50–1.**
- **Left running, it is about $200 a month.**

Two guards against that:

- `budget_email` creates an AWS Budget that emails at 50% of the monthly limit
  and when the forecast passes 100%.
- `make destroy` tears down without leaving billable orphans.

The Kubernetes version matters too. A version in *extended* support costs
$0.60/hour for the control plane instead of $0.10, so the variable describes
how to check. 1.36 is in standard support until about August 2027.

## Run it

```bash
cp terraform/example.tfvars terraform/terraform.tfvars   # set api_allowed_cidrs to your IP/32
make plan       # review it
make apply      # ~15 min; prints the kubeconfig command
make argocd     # port-forward the Argo CD UI and print the admin password
make destroy    # see below
```

**Why `make destroy` and not `terraform destroy`:** the AWS Load Balancer
Controller creates ALBs that Terraform does not know about. They block VPC
deletion and keep billing. [`scripts/destroy.sh`](scripts/destroy.sh) works
in three steps:

1. Removes the ApplicationSets so nothing is re-created.
2. Deletes Ingresses and LoadBalancer Services, then waits until AWS reports
   no load balancers tagged for this cluster.
3. Only then runs `terraform destroy`.

The API endpoint is public but limited to `api_allowed_cidrs`. A variable
validation rejects `0.0.0.0/0`.

## CI

| Job | What it proves |
|---|---|
| terraform | `fmt`, `validate`, and a Trivy misconfiguration scan that fails on HIGH/CRITICAL. Each accepted finding is listed in `terraform/.trivyignore` with its reason. |
| gitops | Every pinned Helm chart version exists in its repository, and the local chart lints. |
| kind-e2e | Installs Argo CD on kind and registers the cluster the way Terraform does. Then checks that **this commit's** Git tree syncs every add-on to Synced/Healthy and that no AWS-only add-on is generated. Then exercises the admission policies with server-side dry runs (five denials with the right reason, compliant and digest-pinned pods admitted, other namespaces untouched), confirms `kubectl top`, and reaches podinfo through its Service. |

## Limits

- **Not yet applied to a real AWS account.** CI covers the Terraform
  statically (validate and scan) and the whole GitOps layer on kind. The
  EKS-specific parts have not run against AWS yet: Pod Identity, the ALB and
  the Secrets Manager store. Running it once is the next step.
- Local Terraform state. For anything shared, use an S3 backend with state
  locking.
- One node group of spot instances. Fine for a demo. Production would add an
  on-demand group for critical add-ons, or Karpenter.

## License

MIT
