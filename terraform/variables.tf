variable "name" {
  description = "Cluster and resource name prefix."
  type        = string
  default     = "gitops-demo"
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "kubernetes_version" {
  description = <<-EOT
    EKS Kubernetes version. Use one in standard support: versions in
    extended support cost $0.60/hour for the control plane instead of $0.10.
    Check with: aws eks describe-cluster-versions --status STANDARD_SUPPORT
  EOT
  type        = string
  default     = "1.36"
}

variable "vpc_cidr" {
  type    = string
  default = "10.42.0.0/16"
}

variable "node_instance_types" {
  description = "Spot instance types for the node group. Several types make spot capacity easier to get."
  type        = list(string)
  default     = ["t3.large", "t3a.large", "m5.large", "m6i.large"]
}

variable "node_count" {
  type    = number
  default = 2
}

variable "api_allowed_cidrs" {
  description = "CIDRs allowed to reach the public Kubernetes API endpoint. Set this to your own IP (x.x.x.x/32)."
  type        = list(string)

  validation {
    condition     = !contains(var.api_allowed_cidrs, "0.0.0.0/0")
    error_message = "Do not open the Kubernetes API to the whole internet; use your IP as x.x.x.x/32."
  }
}

variable "gitops_repo_url" {
  type    = string
  default = "https://github.com/Jayanth1308/eks-gitops-platform"
}

variable "gitops_revision" {
  description = "Git revision Argo CD tracks for this cluster's add-ons and workloads."
  type        = string
  default     = "main"
}

variable "budget_limit_usd" {
  description = "Monthly AWS budget; alerts at 50% actual and 100% forecast."
  type        = number
  default     = 30
}

variable "budget_email" {
  description = "Email for budget alerts. Empty disables the budget."
  type        = string
  default     = ""
}
