resource "kubernetes_namespace_v1" "argo" {
  metadata {
    name = var.argo_ns
  }
}

resource "helm_release" "argocd" {
  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "10.20.0"
  namespace  = var.argo_ns

  values = [templatefile("${path.module}/templates/argocd.values.tftpl", {
    ingress_class = var.ingress_class
    cert_issuer   = var.cert_issuer_prod
    namespace     = var.argo_ns
  })]

  depends_on = [kubernetes_namespace_v1.argo]
}

resource "kubectl_manifest" "argo_secret" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: argo
  namespace: ${var.argo_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: argo
    template:
      metadata:
        labels:
          app.kubernetes.io/part-of: argocd
  dataFrom:
  - extract:
      key: tools/argo
  YAML

  depends_on = [kubernetes_namespace_v1.argo, module.argo_secrets]
}

module "argo_secrets" {
  source = "../modules/vault-push"

  name = "argo"
  path = "tools/argo"
  values = {
    "webhook.github.secret" = var.github_webhook
  }
}

module "external_np_argo" {
  source = "../modules/external-np"

  namespace = var.argo_ns

  depends_on = [kubernetes_namespace_v1.argo]
}

resource "kubectl_manifest" "argocd_transport" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: ServersTransport
metadata:
  name: argocd-transport
  namespace: ${var.argo_ns}
spec:
  insecureSkipVerify: true
  YAML

  depends_on = [kubernetes_namespace_v1.argo]
}
