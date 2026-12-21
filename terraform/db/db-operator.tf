resource "helm_release" "db_operator" {
  name       = "db-operator"
  repository = "https://db-operator.github.io/charts/"
  chart      = "db-operator"
  version    = "4.4.0"
  namespace  = var.pg_ns

  values = [yamlencode({
    resources = {
      requests = { cpu = "10m", memory = "64Mi" }
      limits   = { memory = "256Mi" }
    }
    controller = {
      serviceMonitor = { enabled = true }
    }
  })]

  depends_on = [kubernetes_namespace_v1.pg]
}

# Cluster-scoped, Database resources of all namespaces refer to it by name
resource "kubectl_manifest" "db_instance" {
  yaml_body = yamlencode({
    apiVersion = "kinda.rocks/v1"
    kind       = "DbInstance"
    metadata   = { name = "postgres" }
    spec = {
      engine = "postgres"
      auth = {
        username = { value = "postgres" }
        password = {
          valueFrom = {
            secret = {
              namespace = var.pg_ns
              name      = "postgres-postgresql"
              key       = "postgres-password"
            }
          }
        }
      }
      endpoint = {
        host = { value = "postgres-postgresql.${var.pg_ns}.svc" }
        port = { value = "5432" }
      }
    }
  })

  depends_on = [helm_release.db_operator, helm_release.postgres]
}
