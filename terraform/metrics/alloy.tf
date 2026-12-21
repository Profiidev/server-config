resource "helm_release" "alloy" {
  name       = "alloy"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = "1.16.0"
  namespace  = var.metrics_ns

  values = [templatefile("${path.module}/templates/alloy.values.tftpl", {
    ca_hash = local.ca_hash
  })]

  depends_on = [kubectl_manifest.alloy_sa_token]
}

resource "kubectl_manifest" "alloy_proxy_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: alloy-proxy
  namespace: ${var.metrics_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: alloy-proxy
  dataFrom:
  - extract:
      key: apps/alloy-proxy
  YAML
}

resource "kubectl_manifest" "alloy_oidc_middleware" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: alloy
  namespace: ${var.metrics_ns}
spec:
  plugin:
    traefik-oidc-auth:
      Secret: "urn:k8s:secret:alloy-proxy:secret"
      Provider:
        ClientId: "urn:k8s:secret:positron-alloy:client-id"
        ClientSecret: "urn:k8s:secret:positron-alloy:client-secret"
        Url: "https://profidev.io/api/oauth"
      Scopes:
        - "openid"
        - "profile"
        - "email"
  YAML
}

resource "kubernetes_ingress_v1" "alloy_ingress" {
  metadata {
    name      = "alloy"
    namespace = var.metrics_ns

    annotations = {
      "traefik.ingress.kubernetes.io/router.middlewares"   = "${var.metrics_ns}-alloy@kubernetescrd"
      "traefik.ingress.kubernetes.io/router.tls.options"   = "${var.metrics_ns}-alloy-tls-options@kubernetescrd"
      "external-dns.kubernetes.io/ingress-hostname-source" = "annotation-only"
      "external-dns.kubernetes.io/cloudflare-proxied"      = "true"
      "external-dns.kubernetes.io/hostname"                = "alloy.profidev.io"
      "external-dns.kubernetes.io/target"                  = "cluster.profidev.io"
    }
  }

  spec {
    ingress_class_name = var.ingress_class
    rule {
      host = "alloy.profidev.io"
      http {
        path {
          path      = "/"
          path_type = "ImplementationSpecific"
          backend {
            service {
              name = "alloy"
              port {
                name = "http-metrics"
              }
            }
          }
        }
      }
    }

    tls {
      secret_name = var.cloudflare_cert_var
      hosts = [
        "*.profidev.io",
        "profidev.io"
      ]
    }
  }
}

resource "kubectl_manifest" "alloy_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: alloy-tls-options
  namespace: ${var.metrics_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML
}

# Terraform owns alloy's SA so its token Secret exists before alloy starts:
# alloy caches "secret not found" for ServiceMonitor authorization and never retries.
resource "kubectl_manifest" "alloy_sa" {
  yaml_body = <<YAML
apiVersion: v1
kind: ServiceAccount
metadata:
  name: alloy-metrics
  namespace: ${var.metrics_ns}
YAML
}

# Token for alloy's SA, referenced by kube-prometheus-stack control-plane ServiceMonitors (crd/templates/kube-prom.values.tftpl)
resource "kubectl_manifest" "alloy_sa_token" {
  yaml_body = <<YAML
apiVersion: v1
kind: Secret
metadata:
  name: alloy-sa-token
  namespace: ${var.metrics_ns}
  annotations:
    kubernetes.io/service-account.name: alloy-metrics
type: kubernetes.io/service-account-token
YAML

  depends_on = [kubectl_manifest.alloy_sa]
}
