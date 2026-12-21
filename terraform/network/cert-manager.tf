resource "kubernetes_namespace_v1" "cert" {
  metadata {
    name = var.cert_ns
  }
}

resource "helm_release" "cert_manager" {
  name       = "cert-manager"
  repository = "https://charts.jetstack.io"
  chart      = "cert-manager"
  version    = "v1.21.3"
  namespace  = var.cert_ns

  values = [templatefile("${path.module}/templates/cert-manager.values.tftpl", {})]

  depends_on = [kubernetes_namespace_v1.cert]
}

resource "kubectl_manifest" "cert_manager_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: cert-manager
  namespace: ${var.cert_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: cert-manager
  dataFrom:
  - extract:
      key: certs/cert-manager
  YAML

  depends_on = [kubernetes_namespace_v1.cert]
}

resource "kubectl_manifest" "cert_issuer" {
  for_each = tomap({
    staging = "https://acme-staging-v02.api.letsencrypt.org/directory"
    prod    = "https://acme-v02.api.letsencrypt.org/directory"
  })

  yaml_body = <<YAML
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: ${each.key == "prod" ? var.cert_issuer_prod : var.cert_issuer_staging}
spec:
  acme:
    server: ${each.value}
    privateKeySecretRef:
      name: letsencrypt-${each.key}-issuer-account-key
    solvers:
      - dns01:
          cloudflare:
            apiTokenSecretRef:
              name: cert-manager
              key: cloudflare
  YAML

  depends_on = [helm_release.cert_manager]
}

resource "kubectl_manifest" "cert_manager_k8s_api_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: k8s-api-egress
  namespace: ${var.cert_ns}
spec:
  endpointSelector:
    matchExpressions:
      - key: app.kubernetes.io/name
        operator: In
        values: ["cainjector", "cert-manager", "webhook", "startupapicheck"]
  egress:
    - toCIDRSet:
        - cidr: 0.0.0.0/0
          except:
            - 10.0.0.0/8
            - 172.16.0.0/12
            - 192.168.0.0/16
      toPorts:
        - ports:
            - port: "443"
              protocol: TCP
            - port: "80"
              protocol: TCP
            - port: "53"
              protocol: TCP
  YAML

  depends_on = [kubernetes_namespace_v1.cert]
}

resource "kubernetes_network_policy_v1" "cert_ns" {
  metadata {
    name      = "cert-internal"
    namespace = var.cert_ns
  }

  spec {
    ingress {
      from {
        pod_selector {}
      }
    }
    pod_selector {

    }
    policy_types = ["Ingress"]
  }

  depends_on = [kubernetes_namespace_v1.cert]
}

resource "kubectl_manifest" "acme_allow" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: acme-allow
spec:
  endpointSelector:
    matchLabels:
      acme.cert-manager.io/http01-solver: "true"
  # additive allow, must not isolate the solver pods on its own
  enableDefaultDeny:
    ingress: false
  ingress:
    - fromEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: kube-system
            app.kubernetes.io/name: rke2-ingress-nginx
      toPorts:
        - ports:
            - port: "0"
              protocol: TCP
  YAML
}
