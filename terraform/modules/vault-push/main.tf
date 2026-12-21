terraform {
  required_version = "~> 1.15"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "~> 1.0"
    }
  }
}

# External Secrets writes each key into the Vault path as its own property, other keys of the path stay.
# Removing a key here removes it from Vault (deletionPolicy Delete).
resource "kubernetes_secret_v1" "source" {
  metadata {
    name      = "push-${var.name}"
    namespace = var.secrets_ns
  }

  data = var.values
}

resource "kubectl_manifest" "push" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1alpha1"
    kind       = "PushSecret"
    metadata   = { name = var.name, namespace = var.secrets_ns }
    spec = {
      refreshInterval = "1h0m0s"
      deletionPolicy  = "Delete"
      secretStoreRefs = [{ name = var.store, kind = "ClusterSecretStore" }]
      selector        = { secret = { name = kubernetes_secret_v1.source.metadata[0].name } }
      data = [for key in sort(nonsensitive(keys(var.values))) : {
        match = { secretKey = key, remoteRef = { remoteKey = var.path, property = key } }
      }]
    }
  })
}

resource "terraform_data" "ready" {
  triggers_replace = [kubectl_manifest.push.uid, kubernetes_secret_v1.source.data]

  provisioner "local-exec" {
    command = "kubectl wait -n ${var.secrets_ns} --for=condition=Ready --timeout=2m pushsecrets.external-secrets.io/${var.name}"
  }
}
