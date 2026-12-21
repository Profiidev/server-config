# Cloudflare edge ranges: trusting them keeps Cloudflare's X-Forwarded-For, so logs,
# the bouncer and AppSec see (and ban) the real client instead of the edge IP.
data "http" "cloudflare_ips_v4" {
  url = "https://www.cloudflare.com/ips-v4"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Fetching Cloudflare IPv4 ranges failed."
    }
  }
}

data "http" "cloudflare_ips_v6" {
  url = "https://www.cloudflare.com/ips-v6"

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "Fetching Cloudflare IPv6 ranges failed."
    }
  }
}

locals {
  cloudflare_ips = compact(split("\n", "${data.http.cloudflare_ips_v4.response_body}\n${data.http.cloudflare_ips_v6.response_body}"))
}

resource "kubectl_manifest" "traefik_config" {
  yaml_body = <<YAML
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: rke2-traefik
  namespace: kube-system
spec:
  valuesContent: |-
    experimental:
      fastProxy:
        enabled: true
      plugins:
        traefik-oidc-auth:
          moduleName: "github.com/sevensolutions/traefik-oidc-auth"
          version: "v0.22.0"
        bouncer:
          moduleName: "github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin"
          version: "v1.8.1"

    providers:
      kubernetesCRD:
        allowCrossNamespace: true
        allowExternalNameServices: true
      kubernetesGateway:
        enabled: true
        # experimental route kinds (TCPRoute/TLSRoute/UDPRoute) unused; bundled Traefik watches v1alpha2 TCPRoute, rke2 CRDs serve only v1
        experimentalChannel: false
      kubernetesIngressNginx:
        ingressClass: ${var.ingress_class}
        controllerClass: "k8s.io/ingress-nginx"
        watchIngressWithoutClass: false
        ingressClassByName: false
        allowExternalNameServices: true
        publishedService:
          enabled: true

    ports:
      websecure:
        forwardedHeaders:
          trustedIPs: ${jsonencode(concat(["10.0.0.0/8"], local.cloudflare_ips))}
        proxyProtocol:
          trustedIPs:
            - "10.0.0.0/8"
        http:
          middlewares:
            - kube-system-bouncer@kubernetescrd
      ssh:
        port: 2222
        protocol: TCP
        exposedPort: 2222
        hostPort: 2222
        expose:
          default: true
      sftp:
        port: 2022
        protocol: TCP
        exposedPort: 2022
        hostPort: 2022
        expose:
          default: true

    metrics:
      prometheus:
        serviceMonitor:
          enabled: true
        service:
          enabled: true

    ingressRoute:
      dashboard:
        enabled: true
        matchRule: "Host(`traefik.profidev.io`)"
        entryPoints:
          - websecure
        middlewares:
          - name: oidc-traefik

    logs:
      access:
        enabled: true
        format: json
        fields:
          headers:
            defaultmode: keep
            # Credentials must not land in logs (crowdsec agent, Loki)
            names:
              Cookie: drop
              Authorization: drop
              Proxy-Authorization: drop
  YAML
}

resource "kubectl_manifest" "traefik_crowdsec" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: bouncer
  namespace: kube-system
spec:
  plugin:
    bouncer:
      Enabled: true
      CrowdsecMode: stream
      CrowdsecLapiHost: "crowdsec-service.crowdsec.svc.cluster.local:8080"
      CrowdsecLapiKey: ${random_password.bouncer_key.result}
      CrowdsecAppsecEnabled: true
      CrowdsecAppsecHost: "crowdsec-appsec-service.crowdsec.svc.cluster.local:7422"
      # Fail open: a slow/large request that breaks AppSec inspection, or an AppSec
      # pod restart, must not 403 legitimate traffic on the websecure entrypoint.
      # LAPI decisions (real bans) still block regardless of these.
      CrowdsecAppsecFailureBlock: false
      CrowdsecAppsecUnreachableBlock: false
      ForwardedHeadersTrustedIPs:
        - "10.0.0.0/8"
  YAML
}

resource "kubectl_manifest" "traefik_proxy_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: traefik-proxy
  namespace: kube-system
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: traefik-proxy
  dataFrom:
  - extract:
      key: tools/traefik-proxy
  YAML
}

resource "kubectl_manifest" "traefik_oidc_middleware" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: oidc-traefik
  namespace: kube-system
spec:
  plugin:
    traefik-oidc-auth:
      Secret: "urn:k8s:secret:traefik-proxy:secret"
      Provider:
        ClientId: "urn:k8s:secret:positron-traefik:client-id"
        ClientSecret: "urn:k8s:secret:positron-traefik:client-secret"
        Url: "https://profidev.io/api/oauth"
      Scopes:
        - "openid"
        - "profile"
        - "email"
  YAML
}

resource "kubernetes_network_policy_v1" "traefik_metrics" {
  metadata {
    name      = "traefik-metrics"
    namespace = "kube-system"
  }

  spec {
    pod_selector {
      match_labels = {
        "app.kubernetes.io/name" = "rke2-traefik"
      }
    }

    policy_types = ["Ingress"]

    ingress {
      ports {
        protocol = "TCP"
        port     = 9100
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "coredns_metrics" {
  metadata {
    name      = "coredns-metrics"
    namespace = "kube-system"
  }

  spec {
    pod_selector {
      match_labels = {
        "k8s-app" = "kube-dns"
      }
    }

    policy_types = ["Ingress"]

    ingress {
      ports {
        protocol = "TCP"
        port     = 9153
      }
    }
  }
}

resource "kubectl_manifest" "traefik_global_network_policy" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: traefik-ingress
spec:
  endpointSelector:
    matchLabels:
      app.kubernetes.io/name: rke2-traefik
  enableDefaultDeny:
    ingress: false
  ingress:
    - fromEntities:
        - all
      toPorts:
        - ports:
            - port: "2222"
              protocol: TCP
            - port: "2022"
              protocol: TCP
            - port: "10000"
              protocol: TCP
  YAML
}
