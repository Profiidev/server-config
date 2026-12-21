variable "name" {
  description = "Name of the PushSecret and suffix of its source Secret"
  type        = string
}

variable "path" {
  description = "Vault kv path the keys are written to"
  type        = string
}

variable "values" {
  description = "Keys and secret values to write"
  type        = map(string)
  sensitive   = true
}

variable "secrets_ns" {
  description = "Namespace of the PushSecret and its source Secret"
  type        = string
  default     = "secrets"
}

variable "store" {
  description = "Name of the ClusterSecretStore"
  type        = string
  default     = "vault"
}
