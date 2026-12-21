resource "kubernetes_namespace_v1" "garage" {
  metadata {
    name = var.garage_ns
  }
}

resource "random_password" "garage_token" {
  length  = 32
  special = false
}

resource "helm_release" "garage_webui" {
  name       = "garage-webui"
  repository = "https://helm.noste.dev"
  chart      = "garage-ui"
  version    = "0.14.0"
  namespace  = kubernetes_namespace_v1.garage.metadata[0].name

  values = [templatefile("${path.module}/templates/garage-webui.values.tftpl", {
    namespace       = kubernetes_namespace_v1.garage.metadata[0].name
    cluster         = local.garage_cluster
    ingress_class   = var.ingress_class
    cloudflare_cert = var.cloudflare_cert_var
  })]

  set_sensitive = [{
    name  = "config.garage.admin_token"
    value = random_password.garage_token.result
  }]

  depends_on = [kubectl_manifest.garage_cluster]
}

resource "kubectl_manifest" "garage_proxy_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: garage-proxy
  namespace: ${var.garage_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: garage-proxy
  dataFrom:
  - extract:
      key: tools/garage-proxy
  YAML

  depends_on = [kubernetes_namespace_v1.garage]
}

resource "kubectl_manifest" "garage_oidc_middleware" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: garage
  namespace: ${var.garage_ns}
spec:
  plugin:
    traefik-oidc-auth:
      Secret: "urn:k8s:secret:garage-proxy:secret"
      Provider:
        ClientId: "urn:k8s:secret:positron-garage:client-id"
        ClientSecret: "urn:k8s:secret:positron-garage:client-secret"
        Url: "https://profidev.io/api/oauth"
      Scopes:
        - "openid"
        - "profile"
        - "email"
  YAML

  depends_on = [kubernetes_namespace_v1.garage]
}

resource "kubectl_manifest" "garage_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: garage-tls-options
  namespace: ${var.garage_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML

  depends_on = [kubernetes_namespace_v1.garage]
}
