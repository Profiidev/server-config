locals {
  vault_exec = "kubectl exec -i vault-0 -n ${var.secrets_ns} -- vault"

  # read in the shell, so the secret never lands in the Terraform state
  read_vault_client = <<-EOT
    CLIENT_ID=$(kubectl get secret ${module.vault_oidc.secret_name} -n ${var.secrets_ns} -o jsonpath='{.data.client-id}' | base64 -d)
    CLIENT_SECRET=$(kubectl get secret ${module.vault_oidc.secret_name} -n ${var.secrets_ns} -o jsonpath='{.data.client-secret}' | base64 -d)
  EOT
}

resource "terraform_data" "vault_oidc_policy" {
  input = {
    exec = local.vault_exec
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${var.secrets_ns} -- vault login ${local.vault_token}
      cat ${path.module}/vault-policy.hcl | ${local.vault_exec} policy write admin -
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      set -euo pipefail

      ${self.input.exec} policy delete admin
    EOT
  }
}

resource "terraform_data" "vault_oidc_group" {
  input = {
    exec = local.vault_exec
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      ${self.input.exec} write identity/group name="Vault Admin" type="external" policies="admin"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      set -euo pipefail

      ${self.input.exec} delete identity/group/name/"Vault Admin"
    EOT
  }

  depends_on = [terraform_data.vault_oidc_policy]
}

resource "terraform_data" "vault_oidc_config" {
  input = {
    exec = local.vault_exec
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      ${local.read_vault_client}
      ${local.vault_exec} auth enable oidc

      ${local.vault_exec} write auth/oidc/config \
        oidc_client_id="$CLIENT_ID" \
        oidc_client_secret="$CLIENT_SECRET" \
        default_role="default" \
        oidc_discovery_url="https://profidev.io/api/oauth"

      ${local.vault_exec} write auth/oidc/role/default \
        bound_audiences="$CLIENT_ID" \
        allowed_redirect_uris="https://vault.profidev.io/ui/vault/auth/oidc/oidc/callback" \
        allowed_redirect_uris="http://localhost:8250/oidc/callback" \
        user_claim="email" \
        groups_claim="groups" \
        token_policies="default" \
        oidc_scopes="openid,profile,email"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      set -euo pipefail

      ${self.input.exec} auth disable oidc
    EOT
  }

  depends_on = [terraform_data.vault_oidc_group, module.vault_oidc]
}

# Vault stores the credentials itself, so they are written again if the client changes.
# After rotating the secret run apply with -replace=terraform_data.vault_oidc_credentials
resource "terraform_data" "vault_oidc_credentials" {
  triggers_replace = module.vault_oidc.client_uid

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${var.secrets_ns} -- vault login ${local.vault_token} >/dev/null
      ${local.read_vault_client}
      ${local.vault_exec} write auth/oidc/config \
        oidc_client_id="$CLIENT_ID" \
        oidc_client_secret="$CLIENT_SECRET" \
        default_role="default" \
        oidc_discovery_url="https://profidev.io/api/oauth"
    EOT
  }

  depends_on = [terraform_data.vault_oidc_config]
}

resource "terraform_data" "vault_oidc_group_alias" {
  input = {
    exec        = local.vault_exec
    secrets_ns  = var.secrets_ns
    vault_token = local.vault_token
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      OIDC_ACCESSOR=$(${self.input.exec} auth list -format=json | jq -r '.["oidc/"].accessor')
      INTERNAL_GROUP_ID=$(${self.input.exec} read -format=json identity/group/name/"Vault Admin" | jq -r '.data.id')

      ${self.input.exec} write identity/group-alias name="Vault Admin" mount_accessor="$OIDC_ACCESSOR" canonical_id="$INTERNAL_GROUP_ID"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${self.input.secrets_ns} -- vault login ${self.input.vault_token}
      ALIAS_ID=$(${self.input.exec} list -format=json identity/group-alias/id | jq -r '.[0]')
      ${self.input.exec} delete identity/group-alias/id/"$ALIAS_ID"
    EOT
  }

  depends_on = [terraform_data.vault_oidc_config]
}
