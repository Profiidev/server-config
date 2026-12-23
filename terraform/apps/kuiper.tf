locals {
  kuiper_wildcard_host   = "kuiper.profidev.io"
  kuiper_wildcard_secret = "kuiper-wildcard-tls"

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
    TRUSTED_PROXIES      = module.cloudflare_ips.trusted_proxies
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
    # Quick apps at <app>.kuiper.profidev.io: the wildcard certificate below, no DnsProvider needed
    "CertProvider/kuiper-wildcard" = {
      existingSecret = { secretName = local.kuiper_wildcard_secret }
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
        # Own host without the Cloudflare proxy, it limits uploads to 100 MB and docker pushes a layer in one request
        registry:
          enabled: true
          host: registry.profidev.io
          annotations:
            cert-manager.io/cluster-issuer: ${var.cert_issuer_prod}
            external-dns.kubernetes.io/ingress-hostname-source: annotation-only
            external-dns.kubernetes.io/hostname: registry.profidev.io
            external-dns.kubernetes.io/target: cluster.profidev.io
          tls:
            - hosts:
                - registry.profidev.io
              secretName: kuiper-registry-tls
          s3:
            existingSecret: ${module.kuiper_registry_s3.secret_name}
            endpoint: http://garage.garage.svc.cluster.local:3900
            region: garage
            bucket: kuiper-registry
            secure: false
          extraEgress:
            - toEndpoints:
                - matchLabels:
                    k8s:io.kubernetes.pod.namespace: garage
              toPorts:
                - ports:
                    - port: "3900"
                      protocol: TCP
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

  depends_on = [kubernetes_namespace_v1.kuiper, module.kuiper_secrets, module.kuiper_registry_s3]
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

module "cloudflare_ips" {
  source = "../modules/cloudflare-ips"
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

# Needs var.kuiper_ns in garage_key_namespaces and the kuiper-registry bucket of the db stage
module "kuiper_registry_s3" {
  source = "../modules/garage-key"

  name      = "kuiper-registry-s3"
  namespace = var.kuiper_ns
  buckets   = ["kuiper-registry"]

  # Zot reads the AWS SDK variables, endpoint and region are in its config
  secret_template = {
    accessKeyIdKey     = "AWS_ACCESS_KEY_ID"
    secretAccessKeyKey = "AWS_SECRET_ACCESS_KEY"
    includeRegion      = false
  }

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

# Quick apps: <app>.kuiper.profidev.io resolves without a record of its own. Not proxied, Cloudflare's free
# edge certificate covers only one level below the zone; Traefik serves the Let's Encrypt wildcard instead.
resource "kubectl_manifest" "kuiper_wildcard_dns" {
  yaml_body = <<YAML
apiVersion: externaldns.k8s.io/v1alpha1
kind: DNSEndpoint
metadata:
  name: kuiper-wildcard
  namespace: ${var.kuiper_ns}
spec:
  endpoints:
    - dnsName: "*.${local.kuiper_wildcard_host}"
      recordType: CNAME
      targets:
        - cluster.profidev.io
      providerSpecific:
        - name: cloudflare/proxied
          value: "false"
  YAML

  depends_on = [kubernetes_namespace_v1.kuiper]
}

# In the apps namespace, where CertProvider/kuiper-wildcard reads it
resource "kubectl_manifest" "kuiper_wildcard_cert" {
  yaml_body = <<YAML
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: kuiper-wildcard
  namespace: ${var.kuiper_apps_ns}
spec:
  secretName: ${local.kuiper_wildcard_secret}
  dnsNames:
    - "*.${local.kuiper_wildcard_host}"
  issuerRef:
    kind: ClusterIssuer
    name: ${var.cert_issuer_prod}
  YAML

  # Argo CD creates the apps namespace with the chart
  depends_on = [terraform_data.wait_for_kuiper_crds]
}
