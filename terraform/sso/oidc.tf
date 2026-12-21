# OAuth clients of apps from earlier stages, those of the apps stage are defined there

module "longhorn_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.storage_ns
  name         = "longhorn"
  client_name  = "Longhorn"
  redirect_uri = "https://longhorn.profidev.io/oidc/callback"

  # The Traefik middleware encrypts its session cookie with this
  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "crowdsec_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.crowdsec_ns
  name         = "crowdsec"
  client_name  = "Crowdsec"
  redirect_uri = "https://crowdsec.profidev.io/oidc/callback"

  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "garage_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.garage_ns
  name         = "garage"
  client_name  = "Garage"
  redirect_uri = "https://garage.profidev.io/oidc/callback"

  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "alloy_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.metrics_ns
  name         = "alloy"
  client_name  = "Alloy"
  redirect_uri = "https://alloy.profidev.io/oidc/callback"

  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "traefik_oidc" {
  source = "../modules/positron-oidc"

  namespace    = "kube-system"
  name         = "traefik"
  client_name  = "Traefik"
  redirect_uri = "https://traefik.profidev.io/oidc/callback"

  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "radar_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.radar_ns
  name         = "radar"
  client_name  = "Radar"
  redirect_uri = "https://radar.profidev.io/oidc/callback"

  generate = ["cookie-secret"]

  depends_on = [null_resource.wait_for_positron_crds]
}

module "argocd_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.argo_ns
  name         = "argocd"
  client_name  = "ArgoCD"
  redirect_uri = "https://argocd.profidev.io/auth/callback"
  groups       = ["ArgoCD", "ArgoCD Admin"]

  # Argo CD only reads Secrets with this label
  secret_labels = { "app.kubernetes.io/part-of" = "argocd" }

  depends_on = [null_resource.wait_for_positron_crds]
}

module "grafana_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.metrics_ns
  name         = "grafana"
  client_name  = "Grafana"
  redirect_uri = "https://grafana.profidev.io/login/generic_oauth"
  scopes       = ["openid", "profile", "email", "grafana"]
  groups       = ["Grafana", "Grafana Admin"]

  client_id_key     = "GF_AUTH_GENERIC_OAUTH_CLIENT_ID"
  client_secret_key = "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET"

  depends_on = [null_resource.wait_for_positron_crds, kubectl_manifest.grafana_scope]
}

resource "kubectl_manifest" "grafana_policy" {
  yaml_body = <<YAML
apiVersion: positron.profidev.io/v1alpha1
kind: OAuthPolicy
metadata:
  name: grafana
  namespace: ${var.metrics_ns}
spec:
  name: Grafana
  adopt: true
  claim: role
  default: Viewer
  mappings:
    - group: Grafana Admin
      value: Admin
  YAML

  depends_on = [null_resource.wait_for_positron_crds]
}

resource "kubectl_manifest" "grafana_scope" {
  yaml_body = <<YAML
apiVersion: positron.profidev.io/v1alpha1
kind: OAuthScope
metadata:
  name: grafana
  namespace: ${var.metrics_ns}
spec:
  name: Grafana
  adopt: true
  scope: grafana
  policies:
    - Grafana
  YAML

  depends_on = [kubectl_manifest.grafana_policy]
}

module "vault_oidc" {
  source = "../modules/positron-oidc"

  namespace    = var.secrets_ns
  name         = "vault"
  client_name  = "Vault"
  redirect_uri = "https://vault.profidev.io/ui/vault/auth/oidc/oidc/callback"
  groups       = ["Vault Admin"]

  depends_on = [null_resource.wait_for_positron_crds]
}
