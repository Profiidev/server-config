resource "kubernetes_namespace_v1" "secrets" {
  metadata {
    name = var.secrets_ns
  }
}

resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  repository = "https://charts.external-secrets.io"
  chart      = "external-secrets"
  version    = "2.15.0"
  namespace  = kubernetes_namespace_v1.secrets.metadata[0].name

  values = [templatefile("${path.module}/templates/external-secrets.values.tftpl", {
  })]
}

resource "kubectl_manifest" "cluster_secret_store" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata:
  name: ${var.cluster_secret_store}
spec:
  provider:
    vault:
      server: https://${var.vault_svc}.${var.secrets_ns}.svc:8200
      path: kv
      version: v2
      auth:
        tokenSecretRef:
          namespace: ${var.secrets_ns}
          name: ${var.vault_global_token}
          key: ${var.vault_global_token_prop}
      caProvider:
        type: Secret
        namespace: ${var.secrets_ns}
        name: ${var.vault_cert_var}
        key: ca.crt
  conditions:
    - namespaceSelector:
        matchLabels: {}
  YAML

  depends_on = [helm_release.external_secrets, terraform_data.vault_cert_ready]
}
