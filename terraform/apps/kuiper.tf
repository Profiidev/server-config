locals {
  kuiper_config = {
    SITE_URL             = "https://kuiper.profidev.io"
    ADMIN_GROUP          = "Kuiper Admin"
    SKIP_SETUP           = "true"
    OIDC_ENABLED         = "true"
    OIDC_ISSUER          = "https://profidev.io/api/oauth"
    OIDC_SCOPES          = "openid email profile image"
    OIDC_GROUP_SYNC      = "true"
    OIDC_IMAGE_SYNC      = "true"
    OIDC_PKCE            = "true"
    SSO_INSTANT_REDIRECT = "true"
    SSO_CREATE_USER      = "true"
    SMTP_SERVER          = "smtp.protonmail.ch"
    SMTP_PORT            = "587"
    SMTP_USERNAME        = var.smtp_username
    SMTP_FROM_ADDRESS    = var.smtp_username
    SMTP_FROM_NAME       = "Kuiper"
    SMTP_ENABLED         = "true"
    SMTP_USE_TLS         = "false"
  }

  # Cluster-scoped, the apps in var.kuiper_apps_ns pick one per kind, the default if they name none
  kuiper_providers = {
    "IngressProvider/traefik" = {
      default = true
      traefik = { ingressClass = var.ingress_class, entrypoints = ["websecure"] }
    }
    # The origin certificate of the ClusterExternalSecret, Cloudflare proxies the host
    "CertProvider/cloudflare" = {
      default        = true
      existingSecret = { secretName = var.cloudflare_cert_var, clientAuthCaSecret = var.cloudflare_ca_cert_var }
    }
    "CertProvider/letsencrypt" = {
      certManager = { issuer = var.cert_issuer_prod }
    }
    "DnsProvider/cloudflare" = {
      default     = true
      externalDns = { target = "cluster.profidev.io", cloudflareProxied = true, annotationOnly = true }
    }
    "DatabaseProvider/postgres" = {
      default    = true
      dbOperator = { instance = "postgres" }
    }
    # Needs var.kuiper_apps_ns in garage_key_namespaces of the db stage
    "StorageProvider/garage" = {
      default = true
      garage  = { cluster = "garage", clusterNamespace = "garage" }
    }
    "SecretProvider/vault" = {
      default         = true
      externalSecrets = { store = var.cluster_secret_store }
    }
    "OidcProvider/positron" = {
      default  = true
      positron = { issuerUrl = "https://profidev.io/api/oauth" }
    }
    "NetworkPolicyProvider/cilium" = {
      default = true
      cilium  = { egressPorts = [443] }
    }
  }
}

resource "kubernetes_namespace_v1" "kuiper" {
  metadata {
    name = var.kuiper_ns
  }
}

resource "kubectl_manifest" "kuiper" {
  yaml_body = <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: kuiper
  namespace: ${var.argo_ns}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://profiidev.github.io/helm-charts
    chart: kuiper
    targetRevision: "*"
    helm:
      releaseName: kuiper
      valuesObject:
        secret:
          storeName: ${var.cluster_secret_store}
        config:
          ${indent(10, yamlencode(local.kuiper_config))}
        extraEnvFrom:
          - secretRef:
              name: ${module.kuiper_oidc.secret_name}
          - secretRef:
              name: ${module.kuiper_db.secret_name}
        k8s:
          appsNamespace: ${var.kuiper_apps_ns}
        metrics:
          enabled: true
          serviceMonitor:
            enabled: true
        ingress:
          className: ${var.ingress_class}
          host: kuiper.profidev.io
          annotations:
            external-dns.kubernetes.io/ingress-hostname-source: annotation-only
            external-dns.kubernetes.io/cloudflare-proxied: "true"
            external-dns.kubernetes.io/hostname: kuiper.profidev.io
            external-dns.kubernetes.io/target: cluster.profidev.io
          tls:
            - hosts:
                - kuiper.profidev.io
              secretName: ${var.cloudflare_cert_var}
  destination:
    server: https://kubernetes.default.svc
    namespace: ${var.kuiper_ns}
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

  depends_on = [kubernetes_namespace_v1.kuiper, module.kuiper_secrets]
}

# The chart allows 443 and the API server, mail needs SMTP
resource "kubectl_manifest" "kuiper_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: kuiper-egress
  namespace: ${var.kuiper_ns}
spec:
  endpointSelector:
    matchLabels:
      app: kuiper
  egress:
    - toEntities:
        - all
      toPorts:
        - ports:
            - port: "587"
              protocol: TCP
            - port: "465"
              protocol: TCP
  YAML

  depends_on = [kubernetes_namespace_v1.kuiper]
}

# Argo CD syncs the chart in the background, it installs the provider CRDs
resource "terraform_data" "wait_for_kuiper_crds" {
  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      until kubectl get crd networkpolicyproviders.kuiper.profidev.io >/dev/null 2>&1; do
        echo "Waiting for the Kuiper CRDs..."
        sleep 5
      done
      kubectl wait --for=condition=Established --timeout=1m \
        crd/ingressproviders.kuiper.profidev.io crd/certproviders.kuiper.profidev.io crd/dnsproviders.kuiper.profidev.io crd/databaseproviders.kuiper.profidev.io crd/storageproviders.kuiper.profidev.io crd/secretproviders.kuiper.profidev.io crd/oidcproviders.kuiper.profidev.io crd/networkpolicyproviders.kuiper.profidev.io
    EOT
  }

  depends_on = [kubectl_manifest.kuiper]
}

resource "kubectl_manifest" "kuiper_provider" {
  for_each = local.kuiper_providers

  yaml_body = yamlencode({
    apiVersion = "kuiper.profidev.io/v1alpha1"
    kind       = split("/", each.key)[0]
    metadata   = { name = split("/", each.key)[1] }
    spec       = each.value
  })

  depends_on = [terraform_data.wait_for_kuiper_crds]
}

module "kuiper_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.kuiper_ns
  name         = "kuiper"
  client_name  = "Kuiper"
  redirect_uri = "https://kuiper.profidev.io/api/auth/oidc/callback"
  scopes       = ["openid", "profile", "email", "image"]
  groups       = ["Kuiper", "Kuiper Admin"]
  require_pkce = true

  client_id_key     = "OIDC_CLIENT_ID"
  client_secret_key = "OIDC_CLIENT_SECRET"

  depends_on = [kubernetes_namespace_v1.kuiper]
}

module "kuiper_db" {
  source = "../modules/app-db"

  namespace = var.kuiper_ns

  depends_on = [kubernetes_namespace_v1.kuiper]
}

module "kuiper_secrets" {
  source = "../modules/vault-push"

  name = "kuiper"
  path = "apps/kuiper"
  values = {
    SMTP_PASSWORD = var.smtp_password
  }
}
