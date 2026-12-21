resource "kubernetes_namespace_v1" "radar" {
  metadata {
    name = var.radar_ns
  }
}

resource "helm_release" "radar" {
  name       = "radar"
  repository = "https://skyhook-io.github.io/helm-charts"
  chart      = "radar"
  version    = "1.22.1"
  namespace  = var.radar_ns

  values = [templatefile("${path.module}/templates/radar.values.tftpl", {
    ingress_class       = var.ingress_class
    cloudflare_cert_var = var.cloudflare_cert_var
    namespace           = var.radar_ns
    argo_ns             = var.argo_ns
  })]

  depends_on = [kubernetes_namespace_v1.radar, terraform_data.radar_argocd_token]
}

resource "kubectl_manifest" "radar_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: radar
  namespace: ${var.radar_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: radar
  dataFrom:
  - extract:
      key: tools/radar
  YAML

  depends_on = [kubernetes_namespace_v1.radar]
}

resource "kubectl_manifest" "radar_oidc_middleware" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: radar
  namespace: ${var.radar_ns}
spec:
  plugin:
    traefik-oidc-auth:
      Secret: "urn:k8s:secret:radar:secret"
      Provider:
        ClientId: "urn:k8s:secret:positron-radar:client-id"
        ClientSecret: "urn:k8s:secret:positron-radar:client-secret"
        Url: "https://profidev.io/api/oauth"
      Scopes:
        - "openid"
        - "profile"
        - "email"
  YAML

  depends_on = [kubernetes_namespace_v1.radar]
}

resource "kubectl_manifest" "radar_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: radar-tls-options
  namespace: ${var.radar_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML

  depends_on = [kubernetes_namespace_v1.radar]
}

# rke2's CIS profile only allows same-namespace ingress in kube-system; without this Radar falls back to an API server port-forward
resource "kubernetes_network_policy_v1" "radar_hubble_relay" {
  metadata {
    name      = "radar-hubble-relay"
    namespace = "kube-system"
  }

  spec {
    pod_selector {
      match_labels = {
        "k8s-app" = "hubble-relay"
      }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.radar_ns
          }
        }
      }

      ports {
        protocol = "TCP"
        port     = 4245
      }
    }
  }
}

# Runs in the tools stage, before sso creates the Vault path, so the token lives in its own k8s Secret.
# shortcut: needs argocd-initial-admin-secret; if ArgoCD is reinstalled, delete radar-argocd and taint this to get a new token.
resource "terraform_data" "radar_argocd_token" {
  input = {
    radar_ns = var.radar_ns
    argo_ns  = var.argo_ns
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      if kubectl get secret -n ${self.input.radar_ns} radar-argocd >/dev/null 2>&1; then
        exit 0
      fi

      kubectl rollout status -n ${self.input.argo_ns} deploy/argocd-server --timeout=5m >/dev/null
      TOKEN=$(kubectl get secret -n ${self.input.argo_ns} argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d \
        | kubectl exec -i -n ${self.input.argo_ns} deploy/argocd-server -- sh -c '
          set -e
          read -r P || true
          argocd login localhost:8080 --username admin --password "$P" --insecure --config /tmp/radar-cli >/dev/null
          argocd account generate-token --account radar --config /tmp/radar-cli
          rm -f /tmp/radar-cli')
      test -n "$TOKEN"
      kubectl create secret generic radar-argocd -n ${self.input.radar_ns} --from-literal=token="$TOKEN"
    EOT
  }

  depends_on = [helm_release.argocd, kubernetes_namespace_v1.radar]
}
