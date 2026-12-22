variable "storage_ns" {
  description = "The namespace for storage resources"
  type        = string
}

variable "secrets_ns" {
  description = "The namespace for secrets management resources"
  type        = string
}

variable "cluster_secret_store" {
  description = "The name of the cluster secret store"
  type        = string
}

variable "cloudflare_ca_cert_var" {
  description = "The name of the Cloudflare CA certificate secret"
  type        = string
}

variable "cloudflare_cert_var" {
  description = "The name of the Cloudflare certificate secret"
  type        = string
}

variable "cloudflare_buerger_ca_cert_var" {
  description = "The name of the Cloudflare CA certificate secret for buerger.sh"
  type        = string
}

variable "cloudflare_buerger_cert_var" {
  description = "The name of the Cloudflare certificate secret for buerger.sh"
  type        = string
}

variable "cloudflare_extra_app_ca_cert_var" {
  description = "The name of the Cloudflare CA certificate secret for the extra app domain"
  type        = string
}

variable "cloudflare_extra_app_cert_var" {
  description = "The name of the Cloudflare certificate secret for the extra app domain"
  type        = string
}

variable "ghcr_profidev" {
  description = "The name of the GHCR Profidev secret"
  type        = string
}

variable "vault_svc" {
  description = "The name of the Vault service"
  type        = string
  default     = "vault"
}

variable "vault_cert_var" {
  description = "The name of the Vault TLS secret"
  type        = string
  default     = "vault-tls"
}

variable "vault_global_token" {
  description = "The name of the Vault global token secret"
  type        = string
  default     = "vault-global-token"
}

variable "vault_global_token_prop" {
  description = "The property name for the Vault global token"
  type        = string
  default     = "token"
}

variable "cloudflare_setup_token" {
  description = "Cloudflare API token with Zone SSL and Certificates Edit, used to issue the Origin CA certificates"
  type        = string
  sensitive   = true
}

variable "extra_app_domain" {
  description = "Domain of the extra app, kept out of the repo (secrets.tfvars)"
  type        = string
}
