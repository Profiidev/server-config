variable "namespace" {
  description = "Namespace of the app, where the Database and its Secret live"
  type        = string
}

variable "name" {
  description = "Name of the Database, the database in Postgres is called <namespace>-<name>"
  type        = string
  default     = "db"
}

variable "instance" {
  description = "Name of the DbInstance"
  type        = string
  default     = "postgres"
}

variable "secret_template" {
  description = "Keys of the Secret and their Go templates, see the db-operator docs for the available fields"
  type        = map(string)
  default = {
    DB_URL = "postgres://{{ .Username }}:{{ .Password }}@{{ .Hostname }}:{{ .Port }}/{{ .Database }}?sslmode=disable"
  }
}
