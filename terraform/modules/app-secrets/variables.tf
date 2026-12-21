locals {
  secrets_ns  = "secrets"
  vault_exec  = "kubectl exec vault-0 -n ${local.secrets_ns} -- vault kv patch -mount=kv ${var.secret_path}"
  vault_token = jsondecode(file("${path.module}/../../storage/certs/global_token.json")).token
}

variable "create" {
  description = "Whether to create the app secrets (set to false if the secrets are managed outside of Terraform)"
  type        = bool
  default     = true
}

variable "secret_path" {
  description = "The path in Vault where the app secrets will be stored"
  type        = string
}

variable "cookie_secret" {
  description = "Whether to create a secret key for signing cookies"
  type        = bool
  default     = false
}

variable "additional_secrets" {
  description = "Additional secrets to store in Vault, as a map of variable name to value"
  type        = map(string)
  default     = {}
}
