TF := terraform -chdir=terraform

.PHONY: init plan apply kubeconfig argocd destroy fmt validate

init:
	$(TF) init

plan: init
	$(TF) plan -out=tfplan

apply:
	$(TF) apply tfplan
	$(MAKE) kubeconfig

kubeconfig:
	$$($(TF) output -raw kubeconfig_command)

argocd: kubeconfig
	@echo "admin password: $$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
	kubectl -n argocd port-forward svc/argo-cd-argocd-server 8080:443

destroy:
	scripts/destroy.sh

fmt:
	$(TF) fmt -recursive

validate:
	$(TF) init -backend=false && $(TF) validate
