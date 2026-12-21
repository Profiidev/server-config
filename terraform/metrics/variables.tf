variable "cluster_secret_store" {
  description = "The name of the ClusterSecretStore to use for external secrets"
  type        = string
}

variable "metrics_ns" {
  description = "The namespace where metrics components will be deployed"
  type        = string
}

variable "storage_class" {
  description = "The storage class to use for persistent volumes"
  type        = string
}

variable "ingress_class" {
  description = "The ingress class to use for ingress resources"
  type        = string
}

variable "cloudflare_cert_var" {
  description = "The name of the secret variable containing the Cloudflare certificate"
  type        = string
}

variable "cloudflare_ca_cert_var" {
  description = "The name of the secret variable containing the Cloudflare CA certificate"
  type        = string
}

variable "argo_ns" {
  description = "The namespace where ArgoCD is deployed"
  type        = string
}

variable "discord_token" {
  description = "The token for the Discord bot used by the auto-clean bot"
  type        = string
  sensitive   = true
}

variable "discord_alert_webhook" {
  description = "The webhook URL for sending alerts to Discord"
  type        = string
  sensitive   = true
}
