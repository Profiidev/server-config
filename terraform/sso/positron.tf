locals {
  positron_config = {
    SITE_URL          = "https://profidev.io"
    ALLOWED_ORIGINS   = "http://tauri.localhost,http://localhost:1420,tauri://localhost"
    SMTP_SERVER       = "smtp.protonmail.ch"
    SMTP_PORT         = "587"
    SMTP_USERNAME     = var.smtp_username
    SMTP_FROM_ADDRESS = var.smtp_username
    SMTP_FROM_NAME    = "Positron"
    SMTP_ENABLED      = "true"
    SMTP_USE_TLS      = "false"
    TRUSTED_PROXIES   = module.cloudflare_ips.trusted_proxies
  }
}

resource "kubernetes_namespace_v1" "positron" {
  metadata {
    name = var.positron_ns
  }
}

resource "kubectl_manifest" "positron_app" {
  yaml_body = <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: positron
  namespace: ${var.argo_ns}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://profiidev.github.io/helm-charts
    chart: positron
    targetRevision: "*"
    helm:
      releaseName: positron
      valuesObject:
        secret:
          storeName: ${var.cluster_secret_store}
        config:
          ${indent(10, yamlencode(local.positron_config))}
        extraEnvFrom:
          - secretRef:
              name: ${module.positron_s3.secret_name}
          - secretRef:
              name: ${module.positron_db.secret_name}
        k8s:
          enabled: true
        metrics:
          enabled: true
          serviceMonitor:
            enabled: true
        ingress:
          className: ${var.ingress_class}
          annotations:
            traefik.ingress.kubernetes.io/router.tls.options: ${var.positron_ns}-positron-tls-options@kubernetescrd
            external-dns.kubernetes.io/ingress-hostname-source: annotation-only
            external-dns.kubernetes.io/cloudflare-proxied: "true"
            external-dns.kubernetes.io/hostname: profidev.io
            external-dns.kubernetes.io/target: cluster.profidev.io
          tls:
            - hosts:
                - profidev.io
                - "*.profidev.io"
              secretName: ${var.cloudflare_cert_var}
  destination:
    server: https://kubernetes.default.svc
    namespace: ${var.positron_ns}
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

  depends_on = [kubernetes_namespace_v1.positron, module.positron_secrets]
}
resource "kubectl_manifest" "positron_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: positron-tls-options
  namespace: ${var.positron_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML

  depends_on = [kubernetes_namespace_v1.positron]
}

resource "kubectl_manifest" "positron_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: positron-egress
  namespace: ${var.positron_ns}
spec:
  endpointSelector:
    matchLabels:
      app: positron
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

  depends_on = [kubernetes_namespace_v1.positron]
}

resource "null_resource" "wait_for_positron" {
  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      while [[ $(kubectl get pods -n ${var.positron_ns} -l app=positron -o 'jsonpath={..status.conditions[?(@.type=="Ready")].status}') != "True" ]]; do
        echo "Waiting for Positron to be ready..."
        sleep 5
      done

      echo "Positron is ready!"
    EOT
  }

  depends_on = [kubectl_manifest.positron_app]
}

# Argo CD syncs the chart in the background, its hook job installs the CRDs
resource "null_resource" "wait_for_positron_crds" {
  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      until kubectl get crd oauthscopes.positron.profidev.io >/dev/null 2>&1; do
        echo "Waiting for the Positron CRDs..."
        sleep 5
      done
      kubectl wait --for=condition=Established --timeout=1m crd/oauthscopes.positron.profidev.io
    EOT
  }

  depends_on = [null_resource.wait_for_positron]
}

module "cloudflare_ips" {
  source = "../modules/cloudflare-ips"
}

module "positron_s3" {
  source = "../modules/garage-key"

  name      = "positron-s3"
  namespace = var.positron_ns
  buckets   = ["positron"]

  depends_on = [kubernetes_namespace_v1.positron]
}

module "positron_db" {
  source = "../modules/app-db"

  namespace = var.positron_ns

  depends_on = [kubernetes_namespace_v1.positron]
}

module "positron_secrets" {
  source = "../modules/vault-push"

  name = "positron"
  path = "apps/positron"
  values = {
    SMTP_PASSWORD = var.smtp_password
    APOD_API_KEY  = var.apod_api_key
  }
}
