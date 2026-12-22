locals {
  api_version = "positron.profidev.io/v1alpha1"
  # resource name => name in Positron
  groups = { for group in coalesce(var.groups, [var.client_name]) : lower(replace(group, " ", "-")) => group }
  # The admin group if the client has one, else its only group
  member_group = coalesce(one([for key, group in local.groups : key if endswith(group, " Admin")]), keys(local.groups)[0])
}

resource "kubectl_manifest" "group" {
  for_each = local.groups

  yaml_body = yamlencode({
    apiVersion = local.api_version
    kind       = "Group"
    metadata   = { name = each.key, namespace = var.namespace }
    spec       = { name = each.value, adopt = true }
  })
}

resource "kubectl_manifest" "client" {
  yaml_body = yamlencode({
    apiVersion = local.api_version
    kind       = "OAuthClient"
    metadata   = { name = var.name, namespace = var.namespace }
    spec = {
      name        = var.client_name
      adopt       = true
      redirectUri = var.redirect_uri
      scopes      = var.scopes
      requirePkce = var.require_pkce
      secret = {
        name            = "positron-${var.name}"
        clientIdKey     = var.client_id_key
        clientSecretKey = var.client_secret_key
        labels          = var.secret_labels
        generate        = var.generate
      }
    }
  })
}

resource "kubectl_manifest" "access" {
  for_each = local.groups

  yaml_body = yamlencode({
    apiVersion = local.api_version
    kind       = "OAuthClientAccess"
    metadata   = { name = "${var.name}-${each.key}", namespace = var.namespace }
    spec       = { client = var.client_name, group = each.value }
  })

  depends_on = [kubectl_manifest.group, kubectl_manifest.client]
}

# Positron retries until the user has registered, so access works right after bootstrap
resource "kubectl_manifest" "membership" {
  count = var.member == null ? 0 : 1

  yaml_body = yamlencode({
    apiVersion = local.api_version
    kind       = "GroupMembership"
    metadata   = { name = "${var.name}-${local.member_group}-member", namespace = var.namespace }
    spec       = { group = local.groups[local.member_group], user = var.member }
  })

  depends_on = [kubectl_manifest.group]
}

# The Secret exists once the client is ready
resource "terraform_data" "ready" {
  triggers_replace = kubectl_manifest.client.uid

  provisioner "local-exec" {
    command = <<-EOT
      kubectl wait -n ${var.namespace} --for=condition=Ready --timeout=2m \
        oauthclients.positron.profidev.io/${var.name} \
        ${join(" ", [for name in keys(local.groups) : "oauthclientaccesses.positron.profidev.io/${var.name}-${name}"])}
    EOT
  }

  depends_on = [kubectl_manifest.access]
}
