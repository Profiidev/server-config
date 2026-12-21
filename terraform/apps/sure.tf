resource "kubernetes_namespace_v1" "sure" {
  metadata {
    name = var.sure_ns
  }
}

resource "helm_release" "sure" {
  name       = "sure"
  repository = "https://we-promise.github.io/sure"
  chart      = "sure"
  version    = "0.7.6"
  namespace  = var.sure_ns

  values = [templatefile("${path.module}/templates/sure.values.tftpl", {
    ingress_class       = var.ingress_class
    cloudflare_cert_var = var.cloudflare_cert_var
    namespace           = var.sure_ns
    db_secret           = module.sure_db.secret_name
    config = {
      APP_DOMAIN                        = "sure.profidev.io"
      AUTH_LOCAL_LOGIN_ENABLED          = "false"
      AUTH_LOCAL_ADMIN_OVERRIDE_ENABLED = "false"
      AUTH_JIT_MODE                     = "create_and_link"
      OIDC_ISSUER                       = "https://profidev.io/api/oauth"
      OIDC_REDIRECT_URI                 = "https://sure.profidev.io/auth/openid_connect/callback"
      EMAIL_SENDER                      = var.smtp_username
      SMTP_ADDRESS                      = "smtp.protonmail.ch"
      SMTP_PORT                         = "587"
      SMTP_USERNAME                     = var.smtp_username
      SMTP_AUTHENTICATION               = "plain"
      SMTP_ENABLE_STARTTLS_AUTO         = "true"
    }
  })]

  depends_on = [kubernetes_namespace_v1.sure, module.sure_oidc, module.sure_secrets]
}

resource "kubectl_manifest" "sure_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: sure
  namespace: ${var.sure_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: sure
  dataFrom:
  - extract:
      key: apps/sure
  YAML

  depends_on = [kubernetes_namespace_v1.sure]
}

resource "kubectl_manifest" "sure_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: sure-tls-options
  namespace: ${var.sure_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML

  depends_on = [kubernetes_namespace_v1.sure]
}

resource "kubectl_manifest" "sure_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: sure-egress
  namespace: ${var.sure_ns}
spec:
  endpointSelector:
    matchLabels:
      app.kubernetes.io/name: sure
  egress:
    - toEntities:
        - all
      toPorts:
        - ports:
            - port: "443"
              protocol: TCP
            - port: "587"
              protocol: TCP
            - port: "465"
              protocol: TCP
  YAML

  depends_on = [kubernetes_namespace_v1.sure]
}

module "sure_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.sure_ns
  name         = "sure"
  client_name  = "Sure"
  redirect_uri = "https://sure.profidev.io/auth/openid_connect/callback"
  groups       = ["Sure", "Sure Admin"]

  client_id_key     = "OIDC_CLIENT_ID"
  client_secret_key = "OIDC_CLIENT_SECRET"

  depends_on = [kubernetes_namespace_v1.sure]
}

module "sure_db" {
  source = "../modules/app-db"

  namespace = var.sure_ns

  secret_template = {
    DATABASE_URL = "postgresql://{{ .Username }}:{{ .Password }}@{{ .Hostname }}:{{ .Port }}/{{ .Database }}?sslmode=disable"
  }

  depends_on = [kubernetes_namespace_v1.sure]
}

resource "random_id" "sure_key_base" {
  byte_length = 32
}

resource "random_id" "sure_encryption_primary_key" {
  byte_length = 32
}

resource "random_id" "sure_encryption_deterministic_key" {
  byte_length = 32
}

resource "random_id" "sure_encryption_key_derivation_salt" {
  byte_length = 64
}

resource "random_id" "sure_redis_password" {
  byte_length = 32
}

module "sure_secrets" {
  source = "../modules/vault-push"

  name = "sure"
  path = "apps/sure"
  values = {
    SMTP_PASSWORD                                = var.smtp_password
    SECRET_KEY_BASE                              = random_id.sure_key_base.hex
    ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY         = random_id.sure_encryption_primary_key.hex
    ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY   = random_id.sure_encryption_deterministic_key.hex
    ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT = random_id.sure_encryption_key_derivation_salt.hex
    redis-password                               = random_id.sure_redis_password.hex
  }
}
