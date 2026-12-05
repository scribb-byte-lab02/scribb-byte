# AWS Load Balancer Controller: turns Gateway API objects into ALBs.
#
#   this file     AWS side (IAM role + Pod Identity), and an Argo CD Application that
#                 installs the Gateway API CRDs and the controller
#   gitops repo   the one shared Gateway (platform/gateway/) and each app's HTTPRoute
#
# The Application is created here rather than in the gitops repo because it needs values
# only Terraform knows (cluster name, VPC ID). It is deliberately not under the root
# Application: at teardown, deleting root removes the Gateway while this controller is
# still running to delete the ALB.

locals {
  lbc_service_account = "aws-load-balancer-controller"
}

# --- AWS permissions, through EKS Pod Identity -------------------------------

resource "aws_iam_policy" "load_balancer_controller" {
  name = "${local.cluster_name}-aws-load-balancer-controller"
  # Copied unchanged from the controller's docs/install/iam_policy.json, at the release in
  # var.load_balancer_controller_chart_version. Refresh it when you upgrade the controller.
  policy = file("${path.module}/policies/aws-load-balancer-controller.json")
}

data "aws_iam_policy_document" "pod_identity_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "load_balancer_controller" {
  name               = "${local.cluster_name}-aws-load-balancer-controller"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_assume.json
}

resource "aws_iam_role_policy_attachment" "load_balancer_controller" {
  role       = aws_iam_role.load_balancer_controller.name
  policy_arn = aws_iam_policy.load_balancer_controller.arn
}

# Pods running as this service account get the role's credentials
# (handed out by the eks-pod-identity-agent add-on, see eks.tf).
resource "aws_eks_pod_identity_association" "load_balancer_controller" {
  cluster_name    = aws_eks_cluster.this.name
  namespace       = "kube-system"
  service_account = local.lbc_service_account
  role_arn        = aws_iam_role.load_balancer_controller.arn
}

# --- Argo CD Application: Gateway API CRDs + the controller ------------------

resource "helm_release" "load_balancer_controller_app" {
  name       = "argocd-aws-load-balancer-controller"
  namespace  = "argocd"
  repository = local.argo_helm_repo
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version

  values = [yamlencode({
    applications = {
      aws-load-balancer-controller = {
        namespace = "argocd"
        project   = "default"
        sources = [
          {
            # Gateway API CRDs (standard channel). In the same Application as the controller
            # on purpose: Argo CD applies CRDs before anything else in a sync, and the
            # controller only turns on Gateway support if the CRDs exist when it starts.
            repoURL        = "https://github.com/kubernetes-sigs/gateway-api.git"
            targetRevision = var.gateway_api_version
            path           = "config/crd"
          },
          {
            # The controller. Its chart also brings the AWS-specific Gateway CRDs
            # (LoadBalancerConfiguration, TargetGroupConfiguration, ListenerRuleConfiguration).
            repoURL        = "https://aws.github.io/eks-charts"
            chart          = "aws-load-balancer-controller"
            targetRevision = var.load_balancer_controller_chart_version
            helm = {
              releaseName = "aws-load-balancer-controller"
              valuesObject = {
                clusterName    = aws_eks_cluster.this.name
                region         = var.region
                vpcId          = aws_vpc.this.id # so it doesn't depend on the node metadata service
                serviceAccount = { name = local.lbc_service_account }
                # ALBs send traffic straight to pod IPs (VPC CNI). The default, "instance",
                # would need every app's Service to be a NodePort.
                defaultTargetType = "ip"
              }
            }
          },
        ]
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "kube-system"
        }
        # The chart generates a new webhook certificate every time it is rendered, and Argo CD
        # renders it on every refresh. Ignore those fields, or Argo CD would keep swapping the
        # certificate and breaking the webhook while the pods catch up.
        ignoreDifferences = [
          {
            group             = "admissionregistration.k8s.io"
            kind              = "MutatingWebhookConfiguration"
            jqPathExpressions = [".webhooks[]?.clientConfig.caBundle"]
          },
          {
            group             = "admissionregistration.k8s.io"
            kind              = "ValidatingWebhookConfiguration"
            jqPathExpressions = [".webhooks[]?.clientConfig.caBundle"]
          },
          {
            kind         = "Secret"
            name         = "aws-load-balancer-tls"
            jsonPointers = ["/data"]
          },
        ]
        syncPolicy = {
          automated = {
            prune    = true
            selfHeal = true
          }
          syncOptions = [
            "ServerSideApply=true",          # the Gateway API CRDs are too big for client-side apply
            "RespectIgnoreDifferences=true", # keep the ignored fields above when syncing, too
          ]
        }
      }
    }
  })]

  depends_on = [
    helm_release.argocd,                                       # needs the Application CRD
    aws_eks_pod_identity_association.load_balancer_controller, # credentials must exist before the pods start
    aws_iam_role_policy_attachment.load_balancer_controller,
  ]
}
