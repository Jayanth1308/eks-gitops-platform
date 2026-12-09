# ---- GitOps bridge --------------------------------------------------------
# Terraform does only what Git cannot: create the cluster and its IAM, install
# Argo CD, and hand Argo CD the facts it needs about this cluster (region,
# VPC, IAM roles). Everything that runs in the cluster is defined in gitops/.
#
# The hand-off is the Argo CD cluster secret. Its labels switch add-ons on
# (enable_<addon>: "true") and its annotations carry values the add-on
# ApplicationSets template in, so the same Git tree serves this cluster and
# the kind cluster in CI.

provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
    }
  }
}

provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
  }
}

locals {
  argocd_chart_version      = "10.20.6"
  argocd_apps_chart_version = "2.0.10"
}

resource "helm_release" "argocd" {
  name             = "argo-cd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = local.argocd_chart_version

  values = [file("${path.module}/../gitops/bootstrap/argocd-values.yaml")]

  depends_on = [module.eks]
}

resource "kubernetes_secret_v1" "in_cluster" {
  metadata {
    name      = "in-cluster"
    namespace = "argocd"
    labels = {
      "argocd.argoproj.io/secret-type"    = "cluster"
      environment                         = "aws"
      enable_metrics_server               = "true"
      enable_kube_prometheus_stack        = "true"
      enable_policies                     = "true"
      enable_aws_load_balancer_controller = "true"
      enable_external_secrets             = "true"
      enable_podinfo                      = "true"
    }
    annotations = {
      addons_repo_url      = var.gitops_repo_url
      addons_repo_revision = var.gitops_revision
      cluster_name         = module.eks.cluster_name
      aws_region           = var.region
      aws_vpc_id           = module.vpc.vpc_id
    }
  }

  data = {
    name   = "in-cluster"
    server = "https://kubernetes.default.svc"
    config = jsonencode({ tlsClientConfig = { insecure = false } })
  }

  depends_on = [helm_release.argocd]
}

# The one Application Terraform creates: it points Argo CD at gitops/bootstrap,
# which holds an ApplicationSet per add-on.
resource "helm_release" "bootstrap" {
  name       = "bootstrap"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = local.argocd_apps_chart_version

  values = [yamlencode({
    applications = {
      bootstrap = {
        namespace = "argocd"
        project   = "default"
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_revision
          path           = "gitops/bootstrap/addons"
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
        }
      }
    }
  })]

  depends_on = [kubernetes_secret_v1.in_cluster]
}
