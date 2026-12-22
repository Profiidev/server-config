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

variable "cert_issuer_prod" {
  description = "The cert-manager issuer to use for production certificates"
  type        = string
}

variable "storage_class" {
  description = "The storage class to use for persistent volumes"
  type        = string
}

variable "hibernation_ns" {
  description = "The namespace where hibernation resources will be deployed"
  type        = string
  default     = "hibernation"
}

variable "kuiper_ns" {
  description = "The namespace of Kuiper itself"
  type        = string
  default     = "kuiper"
}

variable "kuiper_apps_ns" {
  description = "The namespace of all apps Kuiper runs"
  type        = string
  default     = "kuiper-apps"
}

variable "forgejo_ns" {
  description = "The namespace for Forgejo resources"
  type        = string
  default     = "forgejo"
}

variable "gluon_ns" {
  description = "The namespace where the gluon token broker will be deployed"
  type        = string
  default     = "gluon"
}

variable "sure_ns" {
  description = "The namespace where Sure is deployed"
  type        = string
  default     = "sure"
}

variable "gitlab_webhook_th_ns" {
  description = "The namespace where the Claude GitLab webhook for TH is deployed"
  type        = string
  default     = "gitlab-webhook-th"
}

variable "pelican_ns" {
  description = "The namespace where the Pelican Panel is deployed"
  type        = string
  default     = "pelican"
}

variable "pelican_system_ns" {
  description = "The namespace where the pelican-k8s gateway and operator are deployed"
  type        = string
  default     = "pelican-system"
}

variable "smtp_password" {
  description = "The password for the SMTP server"
  type        = string
  sensitive   = true
}

variable "smtp_username" {
  description = "The username for the SMTP server"
  type        = string
}
