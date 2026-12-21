resource "kubernetes_namespace_v1" "tailscale" {
  metadata {
    name = var.tailscale_ns
  }
}

resource "helm_release" "tailscale" {
  name       = "tailscale"
  repository = "https://pkgs.tailscale.com/helmcharts"
  chart      = "tailscale-operator"
  version    = "1.106.3"
  namespace  = var.tailscale_ns

  values = [templatefile("${path.module}/templates/tailscale.values.tftpl", {
  })]

  depends_on = [kubernetes_namespace_v1.tailscale]
}

resource "kubectl_manifest" "tailscale_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: operator-oauth
  namespace: ${var.tailscale_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: operator-oauth
  dataFrom:
  - extract:
      key: tools/tailscale
  YAML

  depends_on = [kubernetes_namespace_v1.tailscale]
}

resource "kubectl_manifest" "tailscale_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: tailscale
  namespace: ${var.tailscale_ns}
spec:
  endpointSelector: {}
  egress:
    - toEntities:
        - all
  ingress:
    - fromEntities:
        - all
  YAML

  depends_on = [kubernetes_namespace_v1.tailscale]
}

resource "kubectl_manifest" "tailscale_ingress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumClusterwideNetworkPolicy
metadata:
  name: tailscale-ingress
spec:
  endpointSelector: {}
  # additive allow for every pod, must not isolate kube-system
  enableDefaultDeny:
    ingress: false
  ingress:
    - fromEndpoints:
        - matchLabels:
            k8s:io.kubernetes.pod.namespace: ${var.tailscale_ns}
  YAML

  depends_on = [kubernetes_namespace_v1.tailscale]
}

# pod SNAT randomizes source ports (hard NAT), so peers never connect directly
# and fall back to DERP; a fixed NodePort on the nodes' ExternalIPs gives a reachable endpoint
resource "kubectl_manifest" "tailscale_proxy_class" {
  yaml_body = <<YAML
apiVersion: tailscale.com/v1alpha1
kind: ProxyClass
metadata:
  name: static-endpoints
spec:
  staticEndpoints:
    nodePort:
      ports:
        - port: 30041
  YAML

  depends_on = [helm_release.tailscale]
}

resource "kubectl_manifest" "tailscale_crd" {
  yaml_body = <<YAML
apiVersion: tailscale.com/v1alpha1
kind: Connector
metadata:
  name: tailscale-connector
  namespace: ${var.tailscale_ns}
spec:
  proxyClass: static-endpoints
  hostname: "ubuntu"
  exitNode: true
  subnetRouter:
    advertiseRoutes:
      - "10.42.0.0/16"
      - "10.43.0.0/16"
  YAML

  depends_on = [kubernetes_namespace_v1.tailscale, helm_release.tailscale, kubectl_manifest.tailscale_proxy_class]
}
