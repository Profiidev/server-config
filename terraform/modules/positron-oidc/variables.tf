variable "namespace" {
  description = "The namespace of the app, the Secret with the client credentials is created there"
  type        = string
}

variable "name" {
  description = "The name of the app, the Secret is called positron-<name>"
  type        = string
}

variable "client_name" {
  description = "The name of the OAuth client in Positron"
  type        = string
}

variable "redirect_uri" {
  description = "The redirect URI of the OAuth client"
  type        = string
}

variable "scopes" {
  description = "The default scopes of the OAuth client"
  type        = list(string)
  default     = ["openid", "profile", "email"]
}

variable "groups" {
  description = "The Positron groups to create and give access to the client, defaults to one with the name of the client"
  type        = list(string)
  default     = null
}

variable "require_pkce" {
  description = "Whether to require PKCE for the OAuth client"
  type        = bool
  default     = false
}

variable "client_id_key" {
  description = "The key of the client ID in the Secret"
  type        = string
  default     = "client-id"
}

variable "client_secret_key" {
  description = "The key of the client secret in the Secret"
  type        = string
  default     = "client-secret"
}

variable "secret_labels" {
  description = "Additional labels of the Secret"
  type        = map(string)
  default     = {}
}

variable "generate" {
  description = "Additional keys of the Secret that Positron fills with a random value"
  type        = list(string)
  default     = []
}

variable "member" {
  description = "Email of a user added to the admin group of the client, or its only group"
  type        = string
  default     = "mail@profidev.io"
}
