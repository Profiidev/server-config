locals {
  vault_token = jsondecode(file("${path.module}/../storage/certs/global_token.json")).token
}

variable "positron_ns" {
  description = "The namespace where Positron is deployed"
  type        = string
  default     = "positron"
}

variable "argo_ns" {
  description = "The namespace where ArgoCD is deployed"
  type        = string
}

variable "cluster_secret_store" {
  description = "The name of the ClusterSecretStore to use for external secrets"
  type        = string
}

variable "cloudflare_cert_var" {
  description = "The Vault variable name for the Cloudflare certificate"
  type        = string
}

variable "cloudflare_ca_cert_var" {
  description = "The Vault variable name for the Cloudflare CA certificate"
  type        = string
}

variable "ingress_class" {
  description = "The ingress class to be used"
  type        = string
}

variable "secrets_ns" {
  description = "The namespace where secrets are stored"
  type        = string
}

variable "github_webhook" {
  description = "The secret value for the GitHub webhook"
  type        = string
  sensitive   = true
}

variable "metrics_ns" {
  description = "The namespace where metrics components will be deployed"
  type        = string
}

variable "storage_ns" {
  description = "The namespace for Storage resources"
  type        = string
}

variable "crowdsec_ns" {
  description = "CrowdSec Namespace"
  type        = string
  default     = "crowdsec"
}

variable "garage_ns" {
  description = "The namespace where Garage is deployed"
  type        = string
  default     = "garage"
}

variable "radar_ns" {
  description = "The namespace for Radar resources"
  type        = string
  default     = "radar"
}
