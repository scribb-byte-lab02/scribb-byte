# Argo CD, installed by Terraform so every cluster comes up with it, through the
# same pipeline as the cluster itself. Terraform installs Argo CD and one "root"
# Application here (plus the Load Balancer Controller's Application, in
# load-balancer-controller.tf). Everything else comes from the gitops repo:
#
#   Terraform ──► Argo CD + root Application
#                   └─► watches <gitops>/argocd/<env>/      one Application file per app
#                         ├─► gateway.yaml  ──► <gitops>/platform/gateway/overlays/<env>
#                         └─► demo-app.yaml ──► <gitops>/apps/demo-app/overlays/<env>
#
# To deploy another app, add a file to argocd/<env>/ in the gitops repo. No Terraform change.
#
# UI: kubectl -n argocd port-forward svc/argocd-server 8080:443   -> https://localhost:8080
#     user "admin", password:
#     kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d

locals {
  argo_helm_repo = "https://argoproj.github.io/argo-helm"
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = local.argo_helm_repo
  chart            = "argo-cd"
  version          = var.argocd_chart_version

  values = [yamlencode({
    dex           = { enabled = false } # SSO login for the UI; not used here
    notifications = { enabled = false } # Slack/email on sync events; not used here
  })]

  depends_on = [
    aws_eks_addon.coredns,                  # Argo CD's pods need nodes and DNS
    aws_eks_access_policy_association.this, # whoever runs Terraform needs cluster access first
  ]
}

resource "helm_release" "argocd_root" {
  name       = "argocd-root"
  namespace  = "argocd"
  repository = local.argo_helm_repo
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version

  values = [yamlencode({
    applications = {
      root = {
        namespace = "argocd"
        project   = "default"
        # Deleting root also deletes the Applications under it, and they delete what they
        # created (including ALBs). See Teardown in TUTORIAL.md.
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = "main"
          path           = "argocd/${var.environment}"
        }
        destination = {
          server    = "https://kubernetes.default.svc" # the cluster Argo CD runs in
          namespace = "argocd"
        }
        syncPolicy = {
          automated = {
            prune    = true # an Application file removed from git is removed from the cluster
            selfHeal = true
          }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd] # needs the Application CRD that argo-cd installs
}
