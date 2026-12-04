resource "kubernetes_namespace" "forgejo" {
  metadata {
    name = var.forgejo_ns
  }
}

resource "helm_release" "forgejo" {
  name       = "forgejo"
  repository = "oci://code.forgejo.org/forgejo-helm"
  chart      = "forgejo"
  version    = "17.3.3"
  namespace  = var.forgejo_ns

  values = [templatefile("${path.module}/templates/forgejo.values.tftpl", {
    cluster_issuer = var.cert_issuer_prod
    ingress_class  = var.ingress_class
  })]

  depends_on = [kubernetes_namespace.forgejo]
}

resource "kubectl_manifest" "forgejo_egress" {
  yaml_body = <<YAML
apiVersion: crd.projectcalico.org/v1
kind: NetworkPolicy
metadata:
  name: forgejo
  namespace: ${var.forgejo_ns}
spec:
  order: 10
  namespaceSelector: kubernetes.io/metadata.name == '${var.forgejo_ns}'
  types:
    - Egress
    - Ingress
  egress:
    - action: Allow
  ingress:
    - action: Allow
  YAML

  depends_on = [kubernetes_namespace.forgejo]
}

resource "kubectl_manifest" "forgejo_ssh" {
  yaml_body = <<YAML
# IngressRouteTCP, not Gateway TCPRoute: rke2's bundled Traefik lags the TCPRoute API version rke2's CRDs serve
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: forgejo-ssh
  namespace: ${var.forgejo_ns}
  annotations:
    # rke2 Traefik only reads CRDs with this class (--providers.kubernetescrd.ingressClass)
    kubernetes.io/ingress.class: traefik
spec:
  entryPoints:
    - ssh
  routes:
    - match: HostSNI(`*`)
      services:
        - name: forgejo-ssh
          port: 2222
  YAML

  depends_on = [kubernetes_namespace.forgejo]
}

resource "kubectl_manifest" "forgejo_secret" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: forgejo-secrets
  namespace: ${var.forgejo_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: forgejo-secrets
  dataFrom:
  - extract:
      key: tools/forgejo
  YAML

  depends_on = [kubernetes_namespace.forgejo]
}
