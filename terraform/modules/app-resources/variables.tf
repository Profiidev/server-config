locals {
  db_exec     = "kubectl exec -n ${var.db_ns} postgres-postgresql-0 -c postgresql -- env PGPASSWORD='${var.db_password}' psql -U postgres"
  vault_exec  = "kubectl exec vault-0 -n ${var.secrets_ns} -- vault kv patch -mount=kv ${var.secret_path}"
  vault_token = jsondecode(file("${path.module}/../../storage/certs/global_token.json")).token
  db_url_base = "postgres://postgres:${var.db_password}@postgres-postgresql.${var.db_ns}.svc:5432"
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

variable "db_name" {
  description = "The name of the database to create for the app (if using the db module)"
  type        = string
  default     = null
}

variable "db_url_var" {
  description = "The Vault variable name for the database connection URL (if using the db module)"
  type        = string
  default     = "DB_URL"
}

variable "db_password" {
  description = "The password for the database (if using the db module)"
  type        = string
  default     = "password"
}

variable "db_ns" {
  description = "The namespace where the database is deployed (if using the db module)"
  type        = string
  default     = "postgres"
}

variable "additional_secrets" {
  description = "Additional secrets to store in Vault, as a map of variable name to value"
  type        = map(string)
  default     = {}
}
