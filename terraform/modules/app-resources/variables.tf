locals {
  vault_exec  = "kubectl exec vault-0 -n ${var.secrets_ns} -- vault kv patch -mount=kv ${var.secret_path}"
  vault_token = jsondecode(file("${path.module}/../../storage/certs/global_token.json")).token
}

variable "enabled" {
  description = "Whether to create the app resources"
  type        = bool
  default     = true
}

variable "secrets_ns" {
  description = "The namespace where secrets are stored"
  type        = string
  default     = "secrets"
}

variable "secret_path" {
  description = "The path in Vault where the app secrets will be stored"
  type        = string
}

variable "additional_secrets" {
  description = "Additional secrets to store in Vault, as a map of variable name to value"
  type        = map(string)
  default     = {}
}
