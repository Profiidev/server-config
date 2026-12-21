variable "name" {
  description = "Name of the GarageKey and of the Secret it writes"
  type        = string
}

variable "namespace" {
  description = "Namespace of the consumer, where the GarageKey and its Secret live"
  type        = string
}

variable "buckets" {
  description = "Bucket global aliases the key gets read/write access to"
  type        = list(string)
}

variable "cluster" {
  description = "Name of the GarageCluster the key belongs to"
  type        = string
  default     = "garage"
}

variable "cluster_ns" {
  description = "Namespace of the GarageCluster"
  type        = string
  default     = "garage"
}

variable "secret_template" {
  description = "GarageKey spec.secretTemplate fields; the default matches the S3_* env names apps used from Vault"
  type        = any
  default = {
    accessKeyIdKey     = "S3_ACCESS_KEY"
    secretAccessKeyKey = "S3_SECRET_KEY"
    regionKey          = "S3_REGION"
    endpointKey        = "S3_HOST"
    hostKey            = "S3_HOST_PORT"
    schemeKey          = "S3_SCHEME"
    bucketNameKey      = "S3_BUCKET"
    includeBucketName  = true
    additionalData = {
      S3_FORCE_PATH_STYLE = "true"
    }
  }
}
