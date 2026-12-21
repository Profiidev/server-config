terraform {
  required_version = "~> 1.15"

  required_providers {
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "~> 1.0"
    }
  }
}

# db-operator creates the database and its user, both called <namespace>-<name>,
# and writes the credentials to a Secret in the app's namespace.
resource "kubectl_manifest" "database" {
  yaml_body = yamlencode({
    apiVersion = "kinda.rocks/v1beta1"
    kind       = "Database"
    metadata = {
      name      = var.name
      namespace = var.namespace
    }
    spec = {
      instance          = var.instance
      secretName        = "postgres-${var.name}"
      deletionProtected = true
      credentials = {
        templates = [for key, template in var.secret_template : {
          name     = key
          template = template
          secret   = true
        }]
      }
    }
  })
}

resource "terraform_data" "ready" {
  triggers_replace = kubectl_manifest.database.uid

  provisioner "local-exec" {
    command = "kubectl wait -n ${var.namespace} --for=jsonpath='{.status.status}'=true --timeout=3m databases.kinda.rocks/${var.name}"
  }
}
