resource "kubernetes_namespace_v1" "storage" {
  metadata {
    name = var.storage_ns
  }
}

resource "helm_release" "longhorn" {
  name       = "longhorn"
  repository = "https://charts.longhorn.io"
  chart      = "longhorn"
  version    = "1.13.0"
  namespace  = kubernetes_namespace_v1.storage.metadata[0].name

  values = [templatefile("${path.module}/templates/longhorn.values.tftpl", {
    #! Affinity
    count = 3,
  })]
}

resource "kubectl_manifest" "longhorn_secret" {
  yaml_body = <<YAML
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: longhorn-secret
  namespace: ${kubernetes_namespace_v1.storage.metadata[0].name}
spec:
  refreshInterval: 5m
  secretStoreRef:
    name: ${var.cluster_secret_store}
    kind: ClusterSecretStore
  target:
    name: longhorn-secret
  dataFrom:
  - extract:
      key: tools/longhorn
  YAML

  depends_on = [helm_release.longhorn]
}

resource "kubectl_manifest" "longhorn_db_backup" {
  yaml_body = <<YAML
apiVersion: longhorn.io/v1beta2
kind: RecurringJob
metadata:
  name: longhorn-db-backup
  namespace: ${kubernetes_namespace_v1.storage.metadata[0].name}
spec:
  cron: "0 0/4 * * ?"
  task: backup-force-create
  retain: 24
  concurrency: 1
YAML

  depends_on = [helm_release.longhorn]
}

resource "kubectl_manifest" "longhorn_fs_trim" {
  yaml_body = <<YAML
apiVersion: longhorn.io/v1beta2
kind: RecurringJob
metadata:
  name: longhorn-fs-trim
  namespace: ${kubernetes_namespace_v1.storage.metadata[0].name}
spec:
  # every 4h but off 00:00 and clear of node scrub (03:00) / nix gc (04:00-04:40), which together starved etcd
  cron: "30 2/4 * * ?"
  task: filesystem-trim
  retain: 0
  concurrency: 1
  groups:
  - default
YAML

  depends_on = [helm_release.longhorn]
}

resource "kubectl_manifest" "longhorn_backup_target" {
  yaml_body = <<YAML
apiVersion: longhorn.io/v1beta2
kind: BackupTarget
metadata:
  name: default
  namespace: ${kubernetes_namespace_v1.storage.metadata[0].name}
spec:
  backupTargetURL: "s3://longhorn@garage/"
  credentialSecret: "longhorn-secret"
  pollInterval: 5m0s
YAML

  depends_on = [helm_release.longhorn]
}

resource "kubernetes_annotations" "longhorn_cdi_patch" {
  api_version = "storage.k8s.io/v1"
  kind        = "StorageClass"

  metadata {
    name = "longhorn"
  }

  annotations = {
    "cdi.kubevirt.io/clone-strategy" = "csi-clone"
  }

  depends_on = [helm_release.longhorn]
}
