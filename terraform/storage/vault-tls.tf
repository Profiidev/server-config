# Own CA for the Vault listener, issued by cert-manager (crd stage). Vault, the auto-unseal job and the
# ClusterSecretStore trust ca.crt of the Secret.
resource "kubectl_manifest" "vault_selfsigned_issuer" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Issuer"
    metadata   = { name = "vault-selfsigned", namespace = kubernetes_namespace_v1.secrets.metadata[0].name }
    spec       = { selfSigned = {} }
  })
}

resource "kubectl_manifest" "vault_ca" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata   = { name = "vault-ca", namespace = kubernetes_namespace_v1.secrets.metadata[0].name }
    spec = {
      isCA       = true
      commonName = "vault-ca"
      secretName = "vault-ca"
      duration   = "175200h" # 20 years
      privateKey = { algorithm = "ECDSA", size = 256 }
      issuerRef  = { kind = "Issuer", name = "vault-selfsigned" }
    }
  })

  depends_on = [kubectl_manifest.vault_selfsigned_issuer]
}

resource "kubectl_manifest" "vault_ca_issuer" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Issuer"
    metadata   = { name = "vault-ca", namespace = kubernetes_namespace_v1.secrets.metadata[0].name }
    spec       = { ca = { secretName = "vault-ca" } }
  })

  depends_on = [kubectl_manifest.vault_ca]
}

# shortcut: Vault only reads the certificate at start, so it lives 10 years and cert-manager renews it after
# about 6.7; restart vault-0 once after that renewal, or add Reloader if the lifetime ever gets shorter
resource "kubectl_manifest" "vault_cert" {
  yaml_body = yamlencode({
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata   = { name = var.vault_cert_var, namespace = kubernetes_namespace_v1.secrets.metadata[0].name }
    spec = {
      secretName  = var.vault_cert_var
      commonName  = "${var.vault_svc}.${var.secrets_ns}.svc"
      duration    = "87600h" # 10 years
      privateKey  = { algorithm = "ECDSA", size = 256, rotationPolicy = "Always" }
      usages      = ["server auth", "digital signature", "key encipherment"]
      ipAddresses = ["127.0.0.1"]
      dnsNames = [
        var.vault_svc,
        "${var.vault_svc}.${var.secrets_ns}",
        "${var.vault_svc}.${var.secrets_ns}.svc",
        "${var.vault_svc}.${var.secrets_ns}.svc.cluster.local",
      ]
      issuerRef = { kind = "Issuer", name = "vault-ca" }
    }
  })

  depends_on = [kubectl_manifest.vault_ca_issuer]
}

resource "terraform_data" "vault_cert_ready" {
  triggers_replace = kubectl_manifest.vault_cert.uid

  provisioner "local-exec" {
    command = "kubectl wait -n ${var.secrets_ns} --for=condition=Ready --timeout=2m certificates.cert-manager.io/${var.vault_cert_var}"
  }
}
