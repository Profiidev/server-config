provider "cloudflare" {
  api_token = var.cloudflare_setup_token
}

locals {
  origin_certs = {
    "certs/cloudflare"           = "profidev.io"
    "certs/cloudflare-buerger"   = "buerger.sh"
    "certs/cloudflare-extra-app" = var.extra_app_domain
  }
}

resource "tls_private_key" "origin" {
  for_each  = local.origin_certs
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_cert_request" "origin" {
  for_each        = local.origin_certs
  private_key_pem = tls_private_key.origin[each.key].private_key_pem

  subject {
    common_name = each.value
  }
}

resource "cloudflare_origin_ca_certificate" "origin" {
  for_each           = local.origin_certs
  csr                = tls_cert_request.origin[each.key].cert_request_pem
  hostnames          = ["*.${each.value}", each.value]
  request_type       = "origin-rsa"
  requested_validity = 5475
}

# ca.crt is Cloudflare's Authenticated Origin Pulls CA (public), the services verify Cloudflare's client certificate with it
module "origin_cert_secrets" {
  source   = "../modules/vault-push"
  for_each = local.origin_certs

  name = replace(each.key, "/", "-")
  path = each.key
  values = {
    "tls.crt" = cloudflare_origin_ca_certificate.origin[each.key].certificate
    "tls.key" = tls_private_key.origin[each.key].private_key_pem_pkcs8
    "ca.crt"  = file("${path.module}/certs/authenticated-origin-pull-ca.pem")
  }

  depends_on = [kubectl_manifest.cluster_secret_store]
}

resource "kubectl_manifest" "cloudflare_cert" {
  for_each = tomap({
    "${var.cloudflare_cert_var}"              = { key = "certs/cloudflare", tls = true, props = ["tls.crt", "tls.key"] }
    "${var.cloudflare_ca_cert_var}"           = { key = "certs/cloudflare", tls = false, props = ["ca.crt"] }
    "${var.cloudflare_buerger_cert_var}"      = { key = "certs/cloudflare-buerger", tls = true, props = ["tls.crt", "tls.key"] }
    "${var.cloudflare_buerger_ca_cert_var}"   = { key = "certs/cloudflare-buerger", tls = false, props = ["ca.crt"] }
    "${var.cloudflare_extra_app_cert_var}"    = { key = "certs/cloudflare-extra-app", tls = true, props = ["tls.crt", "tls.key"] }
    "${var.cloudflare_extra_app_ca_cert_var}" = { key = "certs/cloudflare-extra-app", tls = false, props = ["ca.crt"] }
  })

  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ClusterExternalSecret
metadata:
  name: ${each.key}
spec:
  externalSecretName: ${each.key}
  namespaceSelectors:
    - matchLabels: {}
  refreshTime: 60m
  externalSecretSpec:
    target:
      name: ${each.key}
      template:
        type: ${each.value.tls ? "kubernetes.io/tls" : "Opaque"}
    refreshInterval: 60m
    secretStoreRef:
      name: ${var.cluster_secret_store}
      kind: ClusterSecretStore
    data:
      %{for value in each.value.props}
      - secretKey: ${value}
        remoteRef:
          key: ${each.value.key}
          property: ${value}
      %{endfor}
  YAML

  depends_on = [
    helm_release.external_secrets,
    module.origin_cert_secrets,
  ]
}
