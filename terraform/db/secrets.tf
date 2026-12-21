locals {
  smtp_config_map = {
    SMTP_SERVER       = "smtp.protonmail.ch"
    SMTP_PORT         = "587"
    SMTP_USERNAME     = var.smtp_username
    SMTP_PASSWORD     = var.smtp_password
    SMTP_FROM_ADDRESS = var.smtp_username
    SMTP_ENABLED      = "true"
    SMTP_USE_TLS      = "false"
  }
}

module "positron" {
  source = "../modules/app-resources"

  secret_path = "apps/positron"

  additional_secrets = merge(local.smtp_config_map, {
    SITE_URL        = "https://profidev.io"
    APOD_API_KEY    = var.apod_api_key
    SMTP_FROM_NAME  = "Positron"
    ALLOWED_ORIGINS = "http://tauri.localhost,http://localhost:1420,tauri://localhost"
  })
}

module "hibernation" {
  source = "../modules/app-resources"

  secret_path = "db/hibernation"

  additional_secrets = merge(local.smtp_config_map, {
    SITE_URL             = "https://cache.profidev.io"
    SMTP_FROM_NAME       = "Hibernation"
    VIRTUAL_HOST_ROUTING = "true"
  })
}

module "auto_clean_bot" {
  source = "../modules/app-resources"

  secret_path = "apps/auto-clean-bot"

  additional_secrets = {
    RUST_LOG      = "info"
    DISCORD_TOKEN = var.discord_token
  }
}

module "alert_bot" {
  source = "../modules/app-resources"

  secret_path = "apps/alert-bot"

  additional_secrets = {
    proxy = "http://alert-bot-alertmanager-discord.metrics.svc:9094"
    url   = var.discord_alert_webhook
  }
}

module "forgejo" {
  source = "../modules/app-resources"

  secret_path = "tools/forgejo"
}

resource "random_password" "runner_secret" {
  length  = 16
  special = false
}

module "forgejo-runner" {
  source = "../modules/app-resources"

  secret_path = "tools/forgejo-runner"

  additional_secrets = {
    CACHE_SECRET = random_password.runner_secret.result
  }
}

module "sure" {
  source = "../modules/app-resources"

  secret_path = "apps/sure"

  additional_secrets = {
    SMTP_ADDRESS              = local.smtp_config_map.SMTP_SERVER
    SMTP_PORT                 = local.smtp_config_map.SMTP_PORT
    EMAIL_SENDER              = local.smtp_config_map.SMTP_FROM_ADDRESS
    SMTP_USERNAME             = local.smtp_config_map.SMTP_USERNAME
    SMTP_PASSWORD             = local.smtp_config_map.SMTP_PASSWORD
    SMTP_AUTHENTICATION       = "plain"
    SMTP_ENABLE_STARTTLS_AUTO = "true"
  }
}

resource "random_id" "pelican_app_key" {
  byte_length = 32
}

resource "random_password" "pelican_admin_password" {
  length  = 32
  special = false
}

module "pelican" {
  source = "../modules/app-resources"

  secret_path = "apps/pelican"

  additional_secrets = {
    APP_KEY        = "base64:${random_id.pelican_app_key.b64_std}"
    ADMIN_PASSWORD = random_password.pelican_admin_password.result
  }
}
