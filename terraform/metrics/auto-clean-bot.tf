resource "kubectl_manifest" "auto_clean_bot_app" {
  yaml_body = <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: auto-clean-bot
  namespace: ${var.argo_ns}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://profiidev.github.io/helm-charts
    chart: auto-clean-bot
    targetRevision: "*"
    helm:
      releaseName: auto-clean-bot
      valuesObject:
        secret:
          storeName: ${var.cluster_secret_store}
        bot:
          config:
            RUST_LOG: info
          extraEnvFrom:
            - secretRef:
                name: ${module.auto_clean_bot_db.secret_name}

  destination:
    server: https://kubernetes.default.svc
    namespace: ${var.metrics_ns}
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false
    syncOptions:
      - CreateNamespace=false
      - Validate=true
      - PruneLast=true
      - PrunePropagationPolicy=foreground
  YAML
}

module "auto_clean_bot_db" {
  source = "../modules/app-db"

  name      = "auto-clean-bot"
  namespace = var.metrics_ns
}

module "auto_clean_bot_secrets" {
  source = "../modules/vault-push"

  name = "auto-clean-bot"
  path = "apps/auto-clean-bot"
  values = {
    DISCORD_TOKEN = var.discord_token
  }
}
