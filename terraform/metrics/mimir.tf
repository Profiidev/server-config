resource "helm_release" "mimir" {
  name       = "mimir"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "mimir-distributed"
  version    = "6.2.2"
  namespace  = var.metrics_ns

  values = [templatefile("${path.module}/templates/mimir.values.tftpl", {
    namespace = var.metrics_ns
  })]

  depends_on = [kubernetes_config_map_v1.alertmanager_discord]
}

resource "kubectl_manifest" "discord_webhook" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: discord-webhook
  namespace: ${var.metrics_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: discord-webhook
  dataFrom:
  - extract:
      key: apps/alert-bot
  YAML
}

module "alert_bot_secrets" {
  source = "../modules/vault-push"

  name = "alert-bot"
  path = "apps/alert-bot"
  values = {
    url = var.discord_alert_webhook
  }
}

# Alertmanager reads the webhook URL from a file
resource "kubernetes_config_map_v1" "alertmanager_discord" {
  metadata {
    name      = "alertmanager-discord"
    namespace = var.metrics_ns
  }

  data = {
    url = "http://alert-bot-alertmanager-discord.${var.metrics_ns}.svc:9094"
  }
}
