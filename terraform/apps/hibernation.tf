locals {
  hibernation_config = {
    SITE_URL             = "https://cache.profidev.io"
    VIRTUAL_HOST_ROUTING = "true"
    ADMIN_GROUP          = "Hibernation Admin"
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
    SMTP_FROM_NAME       = "Hibernation"
    SMTP_ENABLED         = "true"
    SMTP_USE_TLS         = "false"
  }
}

resource "kubernetes_namespace_v1" "hibernation" {
  metadata {
    name = var.hibernation_ns
  }
}

resource "kubectl_manifest" "hibernation_cache" {
  yaml_body = <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: hibernation
  namespace: ${var.argo_ns}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://profiidev.github.io/helm-charts
    chart: hibernation
    targetRevision: "*"
    helm:
      releaseName: hibernation
      valuesObject:
        secret:
          storeName: ${var.cluster_secret_store}
        config:
          ${indent(10, yamlencode(local.hibernation_config))}
        extraEnvFrom:
          - secretRef:
              name: ${module.hibernation_oidc.secret_name}
          - secretRef:
              name: ${module.hibernation_s3.secret_name}
          - secretRef:
              name: ${module.hibernation_db.secret_name}
        metrics:
          enabled: true
          serviceMonitor:
            enabled: true
            # url_path holds raw paths (store hashes, upload ids, scanner junk), collapse to route shapes
            metricRelabelings:
              - sourceLabels: [url_path]
                regex: '/api/nix/([^/]+)/[^/]+\.narinfo'
                targetLabel: url_path
                replacement: '/api/nix/$1/:hash.narinfo'
              - sourceLabels: [url_path]
                regex: '/api/nix/([^/]+)/nar/[^/]+'
                targetLabel: url_path
                replacement: '/api/nix/$1/nar/:file'
              - sourceLabels: [url_path]
                regex: '/api/cache/push/[^/]+/[0-9]+'
                targetLabel: url_path
                replacement: '/api/cache/push/:id/:part'
              - sourceLabels: [url_path]
                regex: '/api/cache/push/[^/:]+'
                targetLabel: url_path
                replacement: '/api/cache/push/:id'
              - sourceLabels: [url_path]
                regex: '(/api/.*/)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
                targetLabel: url_path
                replacement: '$${1}:id'
              # everything outside /api (frontend, static assets, scanner probes); RE2 has no lookahead
              - sourceLabels: [url_path]
                regex: '/([^a].*|a([^p].*)?|ap([^i].*)?|api([^/].*)?)'
                targetLabel: url_path
                replacement: '/:other'
        ingress:
          className: ${var.ingress_class}
          host: cache.profidev.io
          annotations:
            cert-manager.io/cluster-issuer: ${var.cert_issuer_prod}
            external-dns.kubernetes.io/ingress-hostname-source: annotation-only
            external-dns.kubernetes.io/hostname: cache.profidev.io,*.cache.profidev.io
            external-dns.kubernetes.io/target: cluster.profidev.io
          # exact and wildcard hosts need separate single-host tls entries, else
          # Traefik mis-binds the apex cert and serves the *.profidev.io fallback
          tls:
            - hosts:
                - "cache.profidev.io"
              secretName: cache-tls
            - hosts:
                - "*.cache.profidev.io"
              secretName: cache-wildcard-tls
  destination:
    server: https://kubernetes.default.svc
    namespace: ${var.hibernation_ns}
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

  depends_on = [kubernetes_namespace_v1.hibernation]
}

resource "kubectl_manifest" "hibernation_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: hibernation-egress
  namespace: ${var.hibernation_ns}
spec:
  endpointSelector:
    matchLabels:
      app: hibernation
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

  depends_on = [kubernetes_namespace_v1.hibernation]
}

module "hibernation_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.hibernation_ns
  name         = "hibernation"
  client_name  = "Hibernation"
  redirect_uri = "https://cache.profidev.io/api/auth/oidc/callback"
  scopes       = ["openid", "profile", "email", "image"]
  groups       = ["Hibernation", "Hibernation Admin"]
  require_pkce = true

  client_id_key     = "OIDC_CLIENT_ID"
  client_secret_key = "OIDC_CLIENT_SECRET"

  depends_on = [kubernetes_namespace_v1.hibernation]
}

module "hibernation_s3" {
  source = "../modules/garage-key"

  name      = "hibernation-s3"
  namespace = var.hibernation_ns
  buckets   = ["hibernation"]

  depends_on = [kubernetes_namespace_v1.hibernation]
}

module "hibernation_db" {
  source = "../modules/app-db"

  namespace = var.hibernation_ns

  depends_on = [kubernetes_namespace_v1.hibernation]
}

module "hibernation_secrets" {
  source = "../modules/vault-push"

  name = "hibernation"
  path = "db/hibernation"
  values = {
    SMTP_PASSWORD = var.smtp_password
  }
}
