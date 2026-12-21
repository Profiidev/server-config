variable "garage_ns" {
  description = "The namespace where MinIO will be deployed"
  type        = string
  default     = "garage"
}

variable "storage_class" {
  description = "The storage class to use for persistent volumes"
  type        = string
}

variable "cloudflare_ca_cert_var" {
  description = "The variable name for the Cloudflare CA certificate"
  type        = string
}

variable "cloudflare_cert_var" {
  description = "The variable name for the Cloudflare certificate"
  type        = string
}

variable "ingress_class" {
  description = "The ingress class to use for ingress resources"
  type        = string
}

variable "pg_ns" {
  description = "The namespace where PostgreSQL will be deployed"
  type        = string
  default     = "postgres"
}

