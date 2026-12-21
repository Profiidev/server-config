resource "kubernetes_namespace_v1" "forgejo" {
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
    db_secret      = module.forgejo_db.secret_name
  })]

  depends_on = [kubernetes_namespace_v1.forgejo, module.forgejo_oidc, module.forgejo_s3, module.forgejo_secrets]
}

resource "kubectl_manifest" "forgejo_egress" {
  yaml_body = <<YAML
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: forgejo
  namespace: ${var.forgejo_ns}
spec:
  endpointSelector: {}
  egress:
    - toEntities:
        - all
  ingress:
    - fromEntities:
        - all
  YAML

  depends_on = [kubernetes_namespace_v1.forgejo]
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

  depends_on = [kubernetes_namespace_v1.forgejo]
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

  depends_on = [kubernetes_namespace_v1.forgejo]
}

module "forgejo_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.forgejo_ns
  name         = "forgejo"
  client_name  = "Forgejo"
  redirect_uri = "https://git.profidev.io/user/oauth2/Positron/callback"
  scopes       = ["openid", "profile", "email", "image"]

  client_id_key     = "key"
  client_secret_key = "secret"

  depends_on = [kubernetes_namespace_v1.forgejo]
}

module "forgejo_s3" {
  source = "../modules/garage-key"

  name      = "forgejo-s3"
  namespace = var.forgejo_ns
  buckets   = ["forgejo"]

  secret_template = {
    accessKeyIdKey     = "FORGEJO__storage__MINIO_ACCESS_KEY_ID"
    secretAccessKeyKey = "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY"
    hostKey            = "FORGEJO__storage__MINIO_ENDPOINT"
  }

  depends_on = [kubernetes_namespace_v1.forgejo]
}

module "forgejo_db" {
  source = "../modules/app-db"

  namespace = var.forgejo_ns

  secret_template = {
    FORGEJO__database__HOST   = "{{ .Hostname }}:{{ .Port }}"
    FORGEJO__database__NAME   = "{{ .Database }}"
    FORGEJO__database__USER   = "{{ .Username }}"
    FORGEJO__database__PASSWD = "{{ .Password }}"
  }

  depends_on = [kubernetes_namespace_v1.forgejo]
}

# SSH key Forgejo signs its own commits with (merges, web edits, wiki)
resource "tls_private_key" "forgejo_signing" {
  algorithm = "ED25519"
}

module "forgejo_secrets" {
  source = "../modules/vault-push"

  name = "forgejo"
  path = "tools/forgejo"
  values = {
    privateKey = tls_private_key.forgejo_signing.private_key_openssh
  }
}
