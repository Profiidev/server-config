# cert-manager lives in the crd stage so its webhook CA is ready before the
# garage-operator webhooks in the db stage. Issuers and secrets stay in network.
resource "kubernetes_namespace_v1" "cert" {
  metadata {
    name = var.cert_ns
  }
}

resource "helm_release" "cert_manager" {
  name       = "cert-manager"
  repository = "https://charts.jetstack.io"
  chart      = "cert-manager"
  version    = "v1.21.3"
  namespace  = var.cert_ns

  values = [templatefile("${path.module}/templates/cert-manager.values.tftpl", {})]

  depends_on = [kubernetes_namespace_v1.cert, helm_release.k8s_dashboards]
}
