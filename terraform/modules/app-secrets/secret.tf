resource "terraform_data" "vault_login" {
  input = {
    vault_token = local.vault_token
    secret_ns   = local.secrets_ns
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${self.input.secret_ns} -- vault login ${self.input.vault_token}
    EOT
  }
}

resource "terraform_data" "app_secret" {
  count = var.create ? 1 : 0

  input = {
    secret_path = var.secret_path
    vault_token = local.vault_token
    secret_ns   = local.secrets_ns
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${self.input.secret_ns} -- vault kv put -mount=kv ${self.input.secret_path} dummy="placeholder"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${self.input.secret_ns} -- vault login ${self.input.vault_token}
      kubectl exec vault-0 -n ${self.input.secret_ns} -- vault kv metadata delete -mount=kv ${self.input.secret_path}
     EOT
  }

  depends_on = [terraform_data.vault_login]
}

resource "terraform_data" "app_secret_custom" {
  input = {
    exec           = local.vault_exec
    custom_secrets = var.additional_secrets
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      %{for key, value in self.input.custom_secrets}
      ${self.input.exec} ${key}="${value}"
      %{endfor}
    EOT
  }

  depends_on = [terraform_data.app_secret]
}

resource "terraform_data" "app_remove_dummy" {
  count = var.create ? 1 : 0

  input = {
    secret_path = var.secret_path
    secret_ns   = local.secrets_ns
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail

      kubectl exec vault-0 -n ${self.input.secret_ns} -- vault kv patch -mount=kv -remove-data=dummy ${self.input.secret_path}
    EOT
  }

  depends_on = [terraform_data.app_secret]
}
