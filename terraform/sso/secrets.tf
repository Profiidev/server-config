locals {
  oidc_config_map = {
    SKIP_SETUP           = "true"
    OIDC_ENABLED         = "true"
    OIDC_ISSUER          = "https://profidev.io/api/oauth"
    OIDC_SCOPES          = "openid email profile image"
    OIDC_GROUP_SYNC      = "true"
    OIDC_IMAGE_SYNC      = "true"
    OIDC_PKCE            = "true"
    SSO_INSTANT_REDIRECT = "true"
    SSO_CREATE_USER      = "true"
  }
}

module "longhorn" {
  source = "../modules/app-secrets"

  secret_path   = "tools/longhorn-proxy"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

module "crowdsec" {
  source = "../modules/app-secrets"

  secret_path   = "tools/crowdsec-proxy"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

module "garage" {
  source = "../modules/app-secrets"

  secret_path   = "tools/garage-proxy"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

module "alloy" {
  source = "../modules/app-secrets"

  secret_path   = "apps/alloy-proxy"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

module "treafik" {
  source = "../modules/app-secrets"

  secret_path   = "tools/traefik-proxy"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

module "radar" {
  source = "../modules/app-secrets"

  secret_path   = "tools/radar"
  cookie_secret = true

  depends_on = [null_resource.wait_for_positron]
}

resource "null_resource" "forgejo_ssh" {
  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      cd ${path.module}
      mkdir -p ../storage/certs/forgejo
      if [ ! -f ../storage/certs/forgejo/ssh_key ]; then
        ssh-keygen -t ed25519 -f ../storage/certs/forgejo/ssh_key -N ""
      fi
    EOT
  }
}

data "local_file" "forgejo_ssh_key" {
  filename   = "${path.module}/../storage/certs/forgejo/ssh_key"
  depends_on = [null_resource.forgejo_ssh]
}

module "forgejo" {
  source = "../modules/app-secrets"

  secret_path = "tools/forgejo"
  create      = false

  additional_secrets = {
    privateKey = data.local_file.forgejo_ssh_key.content
  }

  depends_on = [null_resource.wait_for_positron]
}

module "argocd" {
  source = "../modules/app-secrets"

  secret_path = "tools/argo"

  additional_secrets = {
    "webhook.github.secret" = var.github_webhook
  }

  depends_on = [null_resource.wait_for_positron]
}

module "hibernation" {
  source = "../modules/app-secrets"

  secret_path = "db/hibernation"
  create      = false

  additional_secrets = merge(local.oidc_config_map, {
    ADMIN_GROUP = "Hibernation Admin"
  })

  depends_on = [null_resource.wait_for_positron]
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

module "sure" {
  source = "../modules/app-secrets"

  secret_path = "apps/sure"
  create      = false

  additional_secrets = {
    AUTH_LOCAL_LOGIN_ENABLED                     = "false"
    AUTH_LOCAL_ADMIN_OVERRIDE_ENABLED            = "false"
    AUTH_JIT_MODE                                = "create_and_link"
    OIDC_ISSUER                                  = "https://profidev.io/api/oauth"
    OIDC_REDIRECT_URI                            = "https://sure.profidev.io/auth/openid_connect/callback"
    APP_DOMAIN                                   = "sure.profidev.io"
    SECRET_KEY_BASE                              = random_id.sure_key_base.hex
    ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY         = random_id.sure_encryption_primary_key.hex
    ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY   = random_id.sure_encryption_deterministic_key.hex
    ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT = random_id.sure_encryption_key_derivation_salt.hex
    redis-password                               = random_id.sure_redis_password.hex
  }

  depends_on = [null_resource.wait_for_positron]
}
