resource "kubectl_manifest" "cilium_monitors" {
  for_each  = { for d in split("\n---\n", file("${path.module}/manifests/cilium-monitors.yaml")) : yamldecode(d).metadata.name => d }
  yaml_body = each.value

  depends_on = [helm_release.k8s_dashboards]
}
