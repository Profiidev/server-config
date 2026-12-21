terraform {
  required_version = "~> 1.15"

  required_providers {
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "~> 1.0"
    }
  }
}

# Garage access key with read/write on the given buckets. The operator writes
# the credentials to a Secret named after the key in the key's namespace.
resource "kubectl_manifest" "key" {
  # spec.clusterRef is immutable, so a cluster switch must recreate the key
  force_new = true

  yaml_body = yamlencode({
    apiVersion = "garage.rajsingh.info/v1beta1"
    kind       = "GarageKey"
    metadata = {
      name      = var.name
      namespace = var.namespace
    }
    spec = {
      clusterRef = {
        name      = var.cluster
        namespace = var.cluster_ns
      }
      name         = "${var.namespace}-${var.name}"
      neverExpires = true
      bucketPermissions = [for b in var.buckets : {
        # GarageBucket CRs are named <cluster>-<bucket> in the cluster namespace
        bucketRef = {
          name      = "${var.cluster}-${b}"
          namespace = var.cluster_ns
        }
        read  = true
        write = true
      }]
      secretTemplate = merge({ name = var.name }, var.secret_template)
    }
  })
}
