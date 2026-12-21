resource "kubernetes_namespace_v1" "pelican" {
  metadata {
    name = var.pelican_ns
  }
}

resource "kubernetes_namespace_v1" "pelican_system" {
  metadata {
    name = var.pelican_system_ns
  }
}

resource "kubectl_manifest" "pelican_secrets" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: pelican
  namespace: ${var.pelican_ns}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: pelican
  dataFrom:
  - extract:
      key: apps/pelican
  YAML

  depends_on = [kubernetes_namespace_v1.pelican]
}

resource "kubectl_manifest" "pelican_tls_options" {
  yaml_body = <<YAML
apiVersion: traefik.io/v1alpha1
kind: TLSOption
metadata:
  name: pelican-tls-options
  namespace: ${var.pelican_ns}
spec:
  clientAuth:
    clientAuthType: RequireAndVerifyClientCert
    secretNames:
      - ${var.cloudflare_ca_cert_var}
  YAML

  depends_on = [kubernetes_namespace_v1.pelican]
}

# Positron, plugin hub, composer packages and the wings gateway are all public HTTPS
module "pelican_egress" {
  source = "../modules/external-np"

  namespace = var.pelican_ns

  depends_on = [kubernetes_namespace_v1.pelican]
}

# The gateway calls the Panel through its public URL
module "pelican_system_egress" {
  source = "../modules/external-np"

  namespace = var.pelican_system_ns

  depends_on = [kubernetes_namespace_v1.pelican_system]
}

resource "helm_release" "pelican_panel" {
  name       = "pelican-panel"
  repository = "oci://ghcr.io/claiyc/pelican-k8s/charts"
  chart      = "pelican-panel"
  version    = "0.1.6"
  namespace  = var.pelican_ns

  values = [templatefile("${path.module}/templates/pelican-panel.values.tftpl", {
    ingress_class       = var.ingress_class
    cloudflare_cert_var = var.cloudflare_cert_var
    storage_class       = var.storage_class
    namespace           = var.pelican_ns
    db_secret           = module.pelican_db.secret_name
  })]

  depends_on = [kubectl_manifest.pelican_secrets, module.pelican_egress, module.pelican_secrets]
}

# One-time Panel bootstrap: login plugin, break-glass admin and the node the gateway serves.
# Reads secrets from the synced k8s Secret so they never land in Terraform state.
resource "terraform_data" "pelican_setup" {
  input = {
    ns        = var.pelican_ns
    system_ns = var.pelican_system_ns
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      EXEC="kubectl exec -n ${self.input.ns} deploy/pelican-panel -c panel --"
      secret() { kubectl get secret pelican -n ${self.input.ns} -o jsonpath="{.data.$1}" | base64 -d; }

      $EXEC php artisan tinker --execute='app(App\Services\Helpers\PluginService::class)->downloadPluginFromUrl("https://hub.pelican.dev/plugins/generic-oidc-providers/download/276/generic-oidc-providers.zip", "generic-oidc-providers", "49ffce269cc51c4f3aaedeeb8bff9f3153443654d7b803415aaac53bf64254b0");'
      $EXEC php artisan p:plugin:install generic-oidc-providers

      $EXEC php artisan p:user:make --admin=1 --email=admin@profidev.io --username=admin --password="$(secret ADMIN_PASSWORD)"
      # Positron login links to this user by email; promote it if a login already created it
      $EXEC php artisan tinker --execute='(App\Models\User::firstWhere("email", "mail@profidev.io")
        ?? app(App\Services\Users\UserCreationService::class)->handle(["email" => "mail@profidev.io", "username" => "profidev"]))
        ->syncRoles(App\Models\Role::getRootAdmin());'

      NODE_ID=$($EXEC php artisan p:node:make --name=kubernetes --description=pelican-k8s \
        --fqdn=wings.profidev.io --scheme=https --proxy=1 --public=1 --maintenance=0 \
        --maxMemory=0 --overallocateMemory=-1 --maxDisk=0 --overallocateDisk=-1 --maxCpu=0 --overallocateCpu=-1 \
        --uploadSize=100 --daemonListeningPort=8080 --daemonConnectingPort=443 \
        --daemonSFTPPort=2022 --daemonSFTPAlias=cluster.profidev.io --daemonBase=/var/lib/pelican/volumes \
        | grep -oP 'id of \K\d+')
      CONFIG=$($EXEC php artisan p:node:configuration "$NODE_ID" --format=json)

      kubectl create secret generic pelican-node -n ${self.input.system_ns} \
        --from-literal=token_id="$(echo "$CONFIG" | jq -r .token_id)" \
        --from-literal=token="$(echo "$CONFIG" | jq -r .token)"
    EOT
  }

  depends_on = [helm_release.pelican_panel, kubernetes_namespace_v1.pelican_system]
}

# The Panel stores the credentials in its database, so they are written again if the client changes.
# After rotating the secret run apply with -replace=terraform_data.pelican_oidc
resource "terraform_data" "pelican_oidc" {
  input = {
    ns     = var.pelican_ns
    secret = module.pelican_oidc.secret_name
  }

  triggers_replace = module.pelican_oidc.client_uid

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      EXEC="kubectl exec -n ${self.input.ns} deploy/pelican-panel -c panel --"
      secret() { kubectl get secret ${self.input.secret} -n ${self.input.ns} -o jsonpath="{.data.$1}" | base64 -d; }

      $EXEC env CLIENT_ID="$(secret OIDC_CLIENT_ID)" CLIENT_SECRET="$(secret OIDC_CLIENT_SECRET)" php artisan tinker --execute='Boy132\GenericOIDCProviders\Models\GenericOIDCProvider::findOrNew("positron")->forceFill([
        "id" => "positron",
        "display_name" => "Positron",
        "base_url" => "https://profidev.io/api/oauth",
        "client_id" => getenv("CLIENT_ID"),
        "client_secret" => getenv("CLIENT_SECRET"),
        "create_missing_users" => true,
        "link_missing_users" => true,
        "verify_jwt" => false,
        "use_pkce" => true,
      ])->save();'
    EOT
  }

  depends_on = [terraform_data.pelican_setup]
}

resource "helm_release" "pelican_k8s" {
  name       = "pelican-k8s"
  repository = "oci://ghcr.io/claiyc/pelican-k8s/charts"
  chart      = "pelican-k8s"
  version    = "2.4.2"
  namespace  = var.pelican_system_ns

  values = [templatefile("${path.module}/templates/pelican-k8s.values.tftpl", {
    ingress_class  = var.ingress_class
    cluster_issuer = var.cert_issuer_prod
    storage_class  = var.storage_class
  })]

  depends_on = [terraform_data.pelican_setup, module.pelican_system_egress]
}

resource "kubectl_manifest" "pelican_sftp_route" {
  yaml_body = <<YAML
# IngressRouteTCP, not Gateway TCPRoute: rke2's bundled Traefik lags the TCPRoute API version rke2's CRDs serve
apiVersion: traefik.io/v1alpha1
kind: IngressRouteTCP
metadata:
  name: pelican-sftp
  namespace: ${var.pelican_system_ns}
  annotations:
    # rke2 Traefik only reads CRDs with this class (--providers.kubernetescrd.ingressClass)
    kubernetes.io/ingress.class: traefik
spec:
  entryPoints:
    - sftp
  routes:
    - match: HostSNI(`*`)
      services:
        - name: pelican-k8s-gateway-sftp
          port: 2022
  YAML

  depends_on = [kubernetes_namespace_v1.pelican_system]
}

module "pelican_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.pelican_ns
  name         = "pelican"
  client_name  = "Pelican"
  redirect_uri = "https://panel.profidev.io/auth/oauth/callback/positron"
  groups       = ["Pelican", "Pelican Admin"]
  require_pkce = true

  client_id_key     = "OIDC_CLIENT_ID"
  client_secret_key = "OIDC_CLIENT_SECRET"

  depends_on = [kubernetes_namespace_v1.pelican]
}

module "pelican_db" {
  source = "../modules/app-db"

  namespace = var.pelican_ns

  secret_template = {
    DB_HOST     = "{{ .Hostname }}"
    DB_PORT     = "{{ .Port }}"
    DB_DATABASE = "{{ .Database }}"
    DB_USERNAME = "{{ .Username }}"
    DB_PASSWORD = "{{ .Password }}"
  }

  depends_on = [kubernetes_namespace_v1.pelican]
}

resource "random_id" "pelican_app_key" {
  byte_length = 32
}

resource "random_password" "pelican_admin_password" {
  length  = 32
  special = false
}

module "pelican_secrets" {
  source = "../modules/vault-push"

  name = "pelican"
  path = "apps/pelican"
  values = {
    APP_KEY        = "base64:${random_id.pelican_app_key.b64_std}"
    ADMIN_PASSWORD = random_password.pelican_admin_password.result
  }
}
