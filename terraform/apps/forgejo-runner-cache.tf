resource "kubectl_manifest" "forgejo_runner_cache" {
  yaml_body = <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: forgejo-runner-cache
  namespace: ${var.argo_ns}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
spec:
  project: default
  source:
    repoURL: https://profiidev.github.io/helm-charts
    chart: forgejo-runner-s3-cache
    targetRevision: "*"
    helm:
      releaseName: forgejo-runner-cache
      valuesObject:
        secret:
          storeName: ${var.cluster_secret_store}
        extraEnvFrom:
          - secretRef:
              name: ${module.forgejo_runner_s3.secret_name}
          - secretRef:
              name: ${module.forgejo_runner_db.secret_name}
  destination:
    server: https://kubernetes.default.svc
    namespace: ${var.forgejo_ns}
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
      allowEmpty: false
    syncOptions:
      - CreateNamespace=false
      - Validate=true
      - PruneLast=true
      - PrunePropagationPolicy=foreground
  YAML

  depends_on = [kubernetes_namespace_v1.forgejo]
}

module "forgejo_runner_s3" {
  source = "../modules/garage-key"

  name      = "forgejo-runner-s3"
  namespace = var.forgejo_ns
  buckets   = ["forgejo-runner"]

  depends_on = [kubernetes_namespace_v1.forgejo]
}

module "forgejo_runner_db" {
  source = "../modules/app-db"

  name      = "runner"
  namespace = var.forgejo_ns

  depends_on = [kubernetes_namespace_v1.forgejo]
}
