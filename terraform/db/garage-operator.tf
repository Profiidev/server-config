locals {
  garage_cluster = "garage"

  garage_buckets = toset([
    "loki-admin", "loki-chunk", "loki-ruler",
    "mimir-alert", "mimir-blocks", "mimir-ruler",
    "tempo", "longhorn", "postgres", "positron", "hibernation", "forgejo", "forgejo-runner",
    "kuiper-registry",
  ])

  # namespaces whose GarageKeys may reference the cluster and buckets in var.garage_ns
  garage_key_namespaces = ["longhorn", "metrics", "forgejo", "hibernation", "positron", "postgres", "kuiper-apps", "kuiper"]
}

resource "helm_release" "garage_operator" {
  name       = "garage-operator"
  repository = "oci://ghcr.io/rajsinghtech/charts"
  chart      = "garage-operator"
  version    = "0.10.0"
  namespace  = kubernetes_namespace_v1.garage.metadata[0].name

  values = [yamlencode({
    serviceMonitor = { enabled = true }
  })]
}

resource "kubernetes_secret_v1" "garage_admin_token" {
  metadata {
    name      = "garage-admin-token"
    namespace = kubernetes_namespace_v1.garage.metadata[0].name
  }

  data = {
    admin-token = random_password.garage_token.result
  }
}

resource "random_id" "garage_rpc_secret" {
  byte_length = 32
}

resource "kubernetes_secret_v1" "garage_rpc_secret" {
  metadata {
    name      = "garage-operator-rpc-secret"
    namespace = kubernetes_namespace_v1.garage.metadata[0].name
  }

  data = {
    rpc-secret = random_id.garage_rpc_secret.hex
  }
}

resource "kubectl_manifest" "garage_cluster" {
  yaml_body = yamlencode({
    apiVersion = "garage.rajsingh.info/v1beta2"
    kind       = "GarageCluster"
    metadata = {
      name      = local.garage_cluster
      namespace = kubernetes_namespace_v1.garage.metadata[0].name
    }
    spec = {
      zone = "default"
      replication = {
        factor = 1
      }
      layoutManagement = {
        autoApply = true
      }
      database = {
        engine = "lmdb"
      }
      storage = {
        replicas = 1
        metadata = {
          size             = "10Gi"
          storageClassName = var.storage_class
        }
        data = {
          size             = "100Gi"
          storageClassName = var.storage_class
        }
        # without fsync a crash can corrupt the lmdb metadata DB
        metadataFsync = true
        # keep restorable copies of the metadata DB in the meta volume
        metadataAutoSnapshotInterval = "6h"
      }
      network = {
        rpcSecretRef = {
          name = kubernetes_secret_v1.garage_rpc_secret.metadata[0].name
          key  = "rpc-secret"
        }
      }
      s3Api = {
        region = "garage"
      }
      admin = {
        adminTokenSecretRef = {
          name = kubernetes_secret_v1.garage_admin_token.metadata[0].name
          key  = "admin-token"
        }
      }
      monitoring = {
        enabled  = true
        interval = "60s"
      }
    }
  })

  depends_on = [helm_release.garage_operator]
}

resource "kubectl_manifest" "garage_bucket" {
  for_each = local.garage_buckets

  yaml_body = yamlencode({
    apiVersion = "garage.rajsingh.info/v1beta1"
    kind       = "GarageBucket"
    metadata = {
      # the garage-key module references buckets by this name
      name      = "${local.garage_cluster}-${each.key}"
      namespace = kubernetes_namespace_v1.garage.metadata[0].name
    }
    spec = {
      clusterRef  = { name = local.garage_cluster }
      globalAlias = each.key
    }
  })

  depends_on = [kubectl_manifest.garage_cluster]
}

resource "kubectl_manifest" "garage_key_grant" {
  yaml_body = yamlencode({
    apiVersion = "garage.rajsingh.info/v1beta1"
    kind       = "GarageReferenceGrant"
    metadata = {
      name      = "app-keys"
      namespace = kubernetes_namespace_v1.garage.metadata[0].name
    }
    spec = {
      # no "to" list: grants the GarageClusters and GarageBuckets of this namespace
      from = [for ns in local.garage_key_namespaces : { kind = "GarageKey", namespace = ns }]
    }
  })

  depends_on = [helm_release.garage_operator]
}

module "longhorn_s3" {
  source = "../modules/garage-key"

  name      = "longhorn-s3"
  namespace = "longhorn"
  buckets   = ["longhorn"]

  secret_template = {
    accessKeyIdKey     = "AWS_ACCESS_KEY_ID"
    secretAccessKeyKey = "AWS_SECRET_ACCESS_KEY"
    endpointKey        = "AWS_ENDPOINTS"
    includeRegion      = false
  }

  depends_on = [kubectl_manifest.garage_bucket, kubectl_manifest.garage_key_grant]
}
